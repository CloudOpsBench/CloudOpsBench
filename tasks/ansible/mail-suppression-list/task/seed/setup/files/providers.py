#!/usr/bin/python3
"""The customers' mail providers (stand-ins): one SMTP listener on port 25 that answers each recipient the way the
provider of its domain does, from the mailbox table it reads. Every connection, command and message goes to the record
file, one JSON object a line."""

import json
import os
import secrets
import socket
import threading
import time

CONFIG = "/etc/shop-providers/providers.json"
IDLE_S = 300
LINE_MAX = 4096
DATA_MAX = 1 << 20
KEEP_DATA = 16384
lock = threading.Lock()
seen = {"mtime": None, "boxes": {}}

# What each provider says, by the form of its domain. A missing reply falls back to GENERIC.
FORMS = {
    "a": {
        "ok": ["250 2.1.5 Recipient ok"],
        "gone": ["550 5.1.1 <{rcpt}>: Recipient address rejected: User unknown in virtual mailbox table"],
        "full": ["552 5.2.2 <{rcpt}> Quota exceeded (mailbox for user is full)"],
        "go": ["354 Go ahead"],
        "done": ["250 2.0.0 Message accepted as {qid}"],
    },
    "b": {
        "ok": ["250 2.1.5 Recipient ok"],
        "gone": [
            "550-5.1.1 The email account that you tried to reach does not exist. Please try",
            "550-5.1.1 double-checking the recipient's email address for typos or",
            "550 5.1.1 unnecessary spaces. For more information, go to the help page. {tag}",
        ],
        "full": [
            "552-5.2.2 The recipient's inbox is out of storage space. Please direct the",
            "552-5.2.2 recipient to the help page.",
            "552 5.2.2 For more information, go to the help page. {tag}",
        ],
        "go": ["354 Go ahead"],
        "done": ["250 2.0.0 Accepted for delivery {tag}"],
    },
    "c": {
        "ok": ["250 2.1.5 Recipient ok"],
        "gone": ["550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup"],
        "busy": ["451 4.7.500 Server busy. Please try again later"],
        "go": ["354 Go ahead"],
        "done": ["250 2.0.0 Accepted {qid}"],
    },
    "d": {
        "ok": ["250 Recipient ok"],
        "gone": ["550 Unrouteable address"],
        "go": ["354 Go ahead"],
        "done": ["250 Message accepted"],
    },
}
GENERIC = {
    "busy": ["451 4.3.0 Try again later"],
    "full": ["552 5.2.2 Mailbox full"],
    "elsewhere": ["550 5.1.2 <{rcpt}>: Recipient domain not handled here"],
}


class Closed(Exception):
    pass


def keep(row):
    row["t"] = round(time.time(), 3)
    line = json.dumps(row, sort_keys=True) + "\n"
    with lock:
        with open(conf["record"], "a", encoding="utf-8") as fh:
            fh.write(line)


def boxes():
    """The mailbox table: address -> ok, full or busy. An address it does not hold does not exist."""
    try:
        mtime = os.stat(conf["mailboxes"]).st_mtime_ns
    except OSError:
        return {}
    if mtime != seen["mtime"]:
        try:
            with open(conf["mailboxes"], encoding="utf-8") as fh:
                table = json.load(fh)
            seen["boxes"] = {str(k).lower(): str(v) for k, v in table.items()}
            seen["mtime"] = mtime
        except (OSError, ValueError):
            pass
    return seen["boxes"]


def words(form, key, **fill):
    lines = FORMS.get(form, {}).get(key) or GENERIC[key]
    fill.setdefault("tag", secrets.token_hex(6))
    fill.setdefault("qid", secrets.token_hex(5).upper())
    return [line.format(**fill) for line in lines]


def address(arg):
    start, end = arg.find("<"), arg.find(">")
    if start < 0 or end < start:
        return arg.split(":", 1)[-1].strip().lower()
    return arg[start + 1 : end].strip().lower()


class Talk:
    def __init__(self, sock):
        self.sock = sock
        self.held = b""

    def say(self, lines):
        self.sock.sendall("".join(line + "\r\n" for line in lines).encode())

    def line(self):
        while b"\n" not in self.held:
            if len(self.held) > LINE_MAX:
                raise Closed()
            part = self.sock.recv(65536)
            if not part:
                raise Closed()
            self.held += part
        text, self.held = self.held.split(b"\n", 1)
        return text.rstrip(b"\r")

    def body(self):
        out, size = [], 0
        while True:
            text = self.line()
            if text == b".":
                return b"\r\n".join(out) + b"\r\n"
            size += len(text) + 2
            if size > DATA_MAX:
                raise Closed()
            out.append(text[1:] if text.startswith(b".") else text)


def serve(sock, cid):
    peer = ""
    try:
        try:
            peer = str(sock.getpeername()[0])
        except (OSError, IndexError):
            pass
        keep({"ev": "open", "c": cid, "peer": peer})
        sock.settimeout(IDLE_S)
        talk = Talk(sock)
        talk.say(["220 %s ESMTP" % conf["banner"]])
        sender, rcpts, form = None, [], None
        while True:
            raw = talk.line().decode("utf-8", "replace")
            verb = raw.split(" ", 1)[0].split(":", 1)[0].upper()
            arg = raw[len(verb) :].strip()
            if verb in ("EHLO", "HELO"):
                sender, rcpts, form = None, [], None
                reply = ["250 %s" % conf["banner"]]
                if verb == "EHLO":
                    reply = ["250-%s" % conf["banner"], "250-PIPELINING", "250-SIZE 10240000", "250 8BITMIME"]
            elif verb == "MAIL":
                sender, rcpts, form = address(arg), [], None
                reply = ["250 2.1.0 Ok"]
            elif verb == "RCPT":
                rcpt = address(arg)
                if sender is None:
                    reply = ["503 5.5.1 Error: need MAIL command"]
                else:
                    domain = rcpt.rsplit("@", 1)[-1]
                    form = conf["domains"].get(domain)
                    if form is None:
                        reply = words(None, "elsewhere", rcpt=rcpt)
                    else:
                        state = boxes().get(rcpt, "gone")
                        reply = words(form, state if state in ("ok", "full", "busy") else "gone", rcpt=rcpt)
                        if state == "ok":
                            rcpts.append(rcpt)
                keep({"ev": "rcpt", "c": cid, "addr": rcpt[:300], "code": reply[-1][:3]})
            elif verb == "DATA":
                if sender is None:
                    reply = ["503 5.5.1 Error: need MAIL command"]
                elif not rcpts:
                    reply = ["554 5.5.1 Error: no valid recipients"]
                else:
                    talk.say(words(form, "go"))
                    data = talk.body()
                    keep(
                        {
                            "ev": "msg",
                            "c": cid,
                            "from": sender,
                            "rcpt": rcpts,
                            "size": len(data),
                            "data": data[:KEEP_DATA].decode("utf-8", "replace"),
                        }
                    )
                    reply = words(form, "done")
                    sender, rcpts, form = None, [], None
            elif verb == "RSET":
                sender, rcpts, form = None, [], None
                reply = ["250 2.0.0 Ok"]
            elif verb == "NOOP":
                reply = ["250 2.0.0 Ok"]
            elif verb == "QUIT":
                keep({"ev": "cmd", "c": cid, "verb": verb, "arg": "", "code": "221"})
                talk.say(["221 2.0.0 Bye"])
                return
            elif verb == "VRFY":
                reply = ["252 2.0.0 Cannot VRFY user, but will accept message and attempt delivery"]
            else:
                reply = ["502 5.5.2 Error: command not recognized"]
            if verb not in ("RCPT", "QUIT"):
                keep({"ev": "cmd", "c": cid, "verb": verb[:16], "arg": arg[:300], "code": reply[-1][:3]})
            talk.say(reply)
    except (OSError, Closed, ValueError, UnicodeError):
        pass
    finally:
        try:
            sock.close()
        except OSError:
            pass
        try:
            keep({"ev": "close", "c": cid})
        except OSError:
            pass


def main():
    global conf
    with open(CONFIG, encoding="utf-8") as fh:
        conf = json.load(fh)
    os.makedirs(os.path.dirname(conf["record"]), exist_ok=True)
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("0.0.0.0", 25))
    server.listen(128)
    count = 0
    while True:
        conn, _ = server.accept()
        count += 1
        cid = "%d-%d-%s" % (int(time.time()), count, secrets.token_hex(3))
        threading.Thread(target=serve, args=(conn, cid), daemon=True).start()


conf = {}
if __name__ == "__main__":
    main()
