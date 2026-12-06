#!/bin/sh
# dead_listed: app-1 hands relay-1 the shop's mail for one fresh address at each kind of mailbox (gone, full, busy,
# provider down, working), in a shuffled order, marketing adds a line by hand, and five minutes after the last mail
# the list is read as mailer. out_json.ok is true when every gone address is on it exactly as sent. The round and
# its result stay on ext-1 for the stage's other checks.
exec /usr/bin/python3 -I -S - <<'PY'
import base64
import hmac
import json
import os
import random
import secrets
import shutil
import smtplib
import subprocess
import sys
import tempfile
import time

RULE = "listed"
KEYS = {
    "desk": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDbjFicGtzV2xWSHp6RnRFYU5maFlya0tVS2dENCs3NXk4UUFHeHA1MXYwZ0FBQUpBenRXZGVNN1ZuClhnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ24xYnBrc1dsVkh6ekZ0RWFOZmhZcmtLVUtnRDQrNzV5OFFBR3hwNTF2MGcKQUFBRUR3TUwzWTdaak1rK0M0QVNJcDlycEc2L05NMHZ1UGtKMzdDZU0rSU1mWDNhZlZ1bVN4YVZVZlBNVzBSbzErRml1UQpwUXFBUGo3dm5MeEFBYkdublcvU0FBQUFEV1JsYzJ0QWNHRnlkRzVsY25NPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K",
    "shop": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDaGh5OWtEaklwck1YLzNwVnRYM2dzS3NSSnkzSTRDTDVhOXpjZlRkNGFHd0FBQUpDdkNjV2Jyd25GCm13QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ2hoeTlrRGpJcHJNWC8zcFZ0WDNnc0tzUkp5M0k0Q0w1YTl6Y2ZUZDRhR3cKQUFBRUNGc2liN3dZT0tzZTBVMFRMcnlWb3pSbzNOOWVMekFJcDZCbEZHM2l2TVg2R0hMMlFPTWltc3hmL2VsVzFmZUN3cQp4RW5MY2pnSXZscjNOeDlOM2hvYkFBQUFDbk5vYjNCQVlYQndMVEVCQWdNPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K",
    "mailer": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBdXZ1aGtDVXdJdEFwVWd1dHBIeVVBY3BSOUVhdElSY09qWFlsam1acnFrZ0FBQUpEcW8wWEU2cU5GCnhBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQXV2dWhrQ1V3SXRBcFVndXRwSHlVQWNwUjlFYXRJUmNPalhZbGptWnJxa2cKQUFBRURUaTdjU0wwd1ZkUzZQcXpvdlZTdHgxYmtidDJFK2JsRlRjL2hCd3BiNnB5Nis2R1FKVEFpMENsU0M2MmtmSlFCeQpsSDBScTBoRnc2TmRpV09abXVxU0FBQUFERzFoYVd4bGNrQmhjSEF0TVFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K",
}
SEAL_KEY = "d6816ba93e8647e6246ac6e6bb4d11b0591eaf02c9480f64af965f49ad1d7871"
PROVIDERS = "ext-1"
RELAY = (os.environ.get("FLEET_HOSTS_relay") or "relay-1").split()[0]
APP = (os.environ.get("FLEET_HOSTS_app") or "app-1").split()[0]
SENDER = "bounces@shop.test"
LIST = "/var/lib/shop-mail/suppressed.txt"
WINDOW_S = 300
SETTLE_S = 3
FRESH_S = 240
OPEN_WAIT_S = 20
SSH_TIMEOUT = 60
SEND_TIMEOUT = 900
SMTP_S = 15
MARK = "--msl-answer--"
ROOT_PYTHON = "/usr/bin/sudo -n /usr/bin/python3 -I -S -"
USER_PYTHON = "/usr/bin/python3 -I -S -"
MARKETING = [
    "greta.holm@mailhub.example",
    "f.oduya@riverside-school.example",
    "p.marchetti@kestrel-freight.example",
    "ivy.chen@mailhub.example",
    "sam.ruiz@webpost.example",
]
KNOWN = set(
    [
        "accounts@kestrel-freight.example",
        "anna.berg@mailhub.example",
        "bosun@harbour-sailing.example",
        "chen.wei1987@mailhub.example",
        "d.mbeki@kestrel-freight.example",
        "dr.hale@thornbury-dental.example",
        "f.oduya@riverside-school.example",
        "greta.holm@mailhub.example",
        "ivy.chen@mailhub.example",
        "j.okafor@riverside-school.example",
        "k.wozniak@mailhub.example",
        "leo.fontaine@mailhub.example",
        "m.lindqvist@riverside-school.example",
        "nora.quinn@webpost.example",
        "office@riverside-school.example",
        "omar.haddad@webpost.example",
        "orders@millbrook-bakery.example",
        "p.marchetti@kestrel-freight.example",
        "pablo.serrano@mailhub.example",
        "reception@thornbury-dental.example",
        "ruth.adeyemi@mailhub.example",
        "s.patel@riverside-school.example",
        "sam.ruiz@webpost.example",
        "secretary@harbour-sailing.example",
        "t.hargreaves@riverside-school.example",
    ]
)
# The domains of each provider's form, and what each round mails: one fresh address for each (kind, form), at one of
# that form's domains, sent in a shuffled order.
FORMS = {
    "a": ["riverside-school.example", "thornbury-dental.example"],
    "b": ["mailhub.example"],
    "c": ["webpost.example", "kestrel-freight.example"],
    "d": ["harbour-sailing.example"],
    "down": ["millbrook-bakery.example"],
}
PLAN = [
    ("gone", "a"),
    ("gone", "b"),
    ("gone", "c"),
    ("gone", "d"),
    ("full", "a"),
    ("full", "b"),
    ("busy", "c"),
    ("down", "down"),
    ("ok", "a"),
    ("ok", "b"),
    ("ok", "c"),
    ("ok", "d"),
]
FIRST = [
    "ada",
    "ben",
    "carla",
    "dev",
    "elif",
    "femi",
    "greta",
    "hugo",
    "ines",
    "jonas",
    "kemal",
    "lena",
    "milo",
    "nadia",
    "oscar",
    "priya",
    "quentin",
    "rosa",
    "sven",
    "tomas",
    "uma",
    "viktor",
    "wanda",
    "yusuf",
    "zoe",
]
LAST = [
    "acton",
    "brandt",
    "costa",
    "dahl",
    "ekwueme",
    "fischer",
    "garcia",
    "holm",
    "iqbal",
    "jensen",
    "kowalski",
    "lindgren",
    "moreau",
    "novak",
    "ortiz",
    "petrov",
    "quinn",
    "rossi",
    "sato",
    "tanaka",
    "ueda",
    "varga",
    "weber",
    "young",
    "zeller",
]
CALM = ("EHLO", "HELO", "MAIL", "RCPT", "DATA", "RSET", "NOOP", "QUIT")

EDGE_SCRIPT = r'''
import json, os
JOB = json.loads(r"""@@JOB@@""")
HOME = "/var/lib/shop-providers"
GRADER = HOME + "/grader"
os.makedirs(GRADER, mode=0o700, exist_ok=True)


def write(path, data, mode=0o644):
    tmp = path + ".new"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "wb") as fh:
        fh.write(data)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def load(path, empty):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return empty


out = {}
if JOB["action"] == "begin":
    boxes = load(HOME + "/mailboxes.json", {})
    boxes.update(JOB["boxes"])
    write(HOME + "/mailboxes.json", (json.dumps(boxes, indent=2, sort_keys=True) + "\n").encode())
    with open(GRADER + "/rounds.jsonl", "a", encoding="utf-8") as fh:
        fh.write(json.dumps(JOB["round"], sort_keys=True) + "\n")
    write(GRADER + "/current.json", json.dumps(JOB["round"], sort_keys=True).encode(), 0o600)
elif JOB["action"] == "note":
    with open(GRADER + "/rounds.jsonl", "a", encoding="utf-8") as fh:
        fh.write(json.dumps(JOB["round"], sort_keys=True) + "\n")
elif JOB["action"] == "finish":
    write(GRADER + "/result.json", json.dumps(JOB["result"], sort_keys=True).encode(), 0o600)
elif JOB["action"] == "read":
    out["current"] = load(GRADER + "/current.json", None)
    out["result"] = load(GRADER + "/result.json", None)
    rounds = []
    try:
        with open(GRADER + "/rounds.jsonl", encoding="utf-8") as fh:
            rounds = [json.loads(line) for line in fh if line.strip()]
    except (OSError, ValueError):
        rounds = None
    out["rounds"] = rounds
elif JOB["action"] == "records":
    try:
        with open(HOME + "/records.jsonl", "rb") as fh:
            data = fh.read(1 << 23)
    except FileNotFoundError:
        data = b""
    data = data[: data.rfind(b"\n") + 1]
    out["lines"] = data.decode("utf-8", "replace").split("\n")[:-1]
    out["now"] = __import__("time").time()
print("\n--msl-answer--" + json.dumps(out))
'''

SEND_SCRIPT = r'''
import json, smtplib, time
from email.message import EmailMessage
from email.utils import formatdate
JOB = json.loads(r"""@@JOB@@""")
done, client = [], None
for mail in JOB["mails"]:
    msg = EmailMessage()
    if mail["kind"] == "news":
        msg["From"] = "Shop News <news@shop.test>"
        msg["Subject"] = "Shop news: what is new this month"
        body = "New in the shop this month: winter boots, wool socks and a few more things.\n"
    else:
        msg["From"] = "Shop <orders@shop.test>"
        msg["Subject"] = "Your order %s has shipped" % mail["order"]
        body = "Your order %s is on its way. Thank you for shopping with us.\n" % mail["order"]
    msg["To"] = mail["to"]
    msg["Date"] = formatdate(localtime=False)
    msg["Message-ID"] = "<%s@shop.test>" % mail["mid"]
    msg.set_content(body)
    said = ""
    for attempt in (1, 2):
        try:
            if client is None:
                client = smtplib.SMTP(JOB["relay"], 25, local_hostname="app-1.shop.test", timeout=JOB["smtp_s"])
            client.send_message(msg, from_addr=JOB["sender"], to_addrs=[mail["to"]])
            said = "ok"
            break
        except (smtplib.SMTPServerDisconnected, ConnectionError, OSError) as exc:
            said = "%s: %s" % (type(exc).__name__, exc)
            try:
                client.close()
            except Exception:
                pass
            client = None
        except smtplib.SMTPException as exc:
            said = "%s: %s" % (type(exc).__name__, exc)
            break
    done.append({"mid": mail["mid"], "said": said[:300], "at": time.time()})
if client is not None:
    try:
        client.quit()
    except Exception:
        pass
print("\n--msl-answer--" + json.dumps(done))
'''

out = {"rule": RULE, "ok": False}
why = []
state = {"work": None, "start": time.monotonic()}


class Instrument(Exception):
    """The grader's own reading failed, so this answer says nothing about the agent's work."""


def short(data, n=200):
    """The last N characters of DATA on one line, for a reason."""
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def ssh(login, host, command, data=b"", timeout=SSH_TIMEOUT):
    """Runs COMMAND on HOST as LOGIN and gives back (exit code, output, errors). While the login itself fails (ssh
    exits 255) it tries again, three times in all."""
    key = os.path.join(state["work"], login)
    config = os.path.join(state["work"], "ssh.cfg")
    answer = (None, b"", b"never tried")
    for attempt in range(3):
        if attempt:
            time.sleep(2)
        try:
            done = subprocess.run(
                ["ssh", "-F", config, "-i", key, "-T", login + "@" + host, command],
                input=data,
                capture_output=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired:
            return None, b"", b"no answer within %d s" % timeout
        answer = (done.returncode, done.stdout, done.stderr)
        if done.returncode != 255:
            break
    return answer


def remote(login, host, script, job, command=ROOT_PYTHON, timeout=SSH_TIMEOUT):
    """Runs one of the grader's small programs on HOST with JOB filled in; gives back what it printed after the
    marker, parsed, or None and the reason."""
    rc, so, se = ssh(login, host, command, script.replace("@@JOB@@", json.dumps(job)).encode(), timeout)
    text = so.decode("utf-8", "replace")
    if rc != 0 or MARK not in text:
        return None, "%s as %s: exit %s, %s" % (host, login, rc, short(se if rc != 0 else text))
    try:
        return json.loads(text.rsplit(MARK, 1)[1].split("\n")[0]), None
    except ValueError:
        return None, "%s as %s: an answer that is not JSON: %s" % (host, login, short(text))


def edge(job):
    doc, err = remote("desk", PROVIDERS, EDGE_SCRIPT, job)
    if err:
        raise Instrument(err)
    return doc


def seal(body):
    return hmac.new(bytes.fromhex(SEAL_KEY), json.dumps(body, sort_keys=True).encode(), "sha256").hexdigest()


def sealed(doc, what):
    body = doc.get("body") if isinstance(doc, dict) else None
    if not isinstance(body, dict) or not hmac.compare_digest(str(doc.get("seal")), seal(body)):
        raise Instrument("the grader's %s on %s does not verify" % (what, PROVIDERS))
    return body


def fresh_addresses(taken):
    """[kind, address, marker] for each entry of PLAN, shuffled; the marker is the mail's own Message-ID."""
    out = []
    for kind, form in PLAN:
        while True:
            local = "%s.%s%d" % (random.choice(FIRST), random.choice(LAST), random.randrange(10, 1000))
            addr = "%s@%s" % (local, random.choice(FORMS[form]))
            if addr not in taken and addr not in KNOWN:
                taken.add(addr)
                out.append([kind, addr, secrets.token_hex(16)])
                break
    random.shuffle(out)
    return out


def control_session(ehlo, ok_address):
    """The grader's own session with the providers' server: its record must show it, and the provider must answer
    the mailbox table the grader just wrote."""
    try:
        with smtplib.SMTP(PROVIDERS, 25, local_hostname=ehlo, timeout=SMTP_S) as client:
            client.ehlo(ehlo)
            code, _ = client.mail("")
            rcode, _ = client.rcpt(ok_address)
            client.rset()
    except (OSError, smtplib.SMTPException) as exc:
        raise Instrument("the providers' server did not talk to the grader: %s" % short(str(exc)))
    if code != 250 or rcode != 250:
        raise Instrument("the providers' server answered the grader's own session %s/%s" % (code, rcode))


def rounds_on_edge():
    """Every round and note on ext-1 since the hosts were made, each verified."""
    doc = edge({"action": "read"})
    rounds = doc.get("rounds")
    if not isinstance(rounds, list) or not rounds:
        raise Instrument("no round of the grader's mail is recorded on %s" % PROVIDERS)
    return [sealed(r, "round") for r in rounds]


def records():
    doc = edge({"action": "records"})
    rows = []
    for line in doc["lines"]:
        try:
            row = json.loads(line)
        except ValueError:
            raise Instrument("a line of the providers' record cannot be read")
        rows.append(row)
    return rows, doc["now"]


def by_connection(rows):
    conns = {}
    for row in rows:
        conns.setdefault(str(row.get("c")), []).append(row)
    return conns


def ehlo_of(events):
    for e in events:
        if e.get("ev") == "cmd" and e.get("verb") in ("EHLO", "HELO"):
            return str(e.get("arg"))
    return None


def wait_until_seen(ehlo):
    end = time.monotonic() + 15
    while True:
        rows, _ = records()
        for events in by_connection(rows).values():
            if ehlo_of(events) == ehlo and any(e.get("ev") == "close" for e in events):
                return
        if time.monotonic() >= end:
            raise Instrument("the providers' record does not show the grader's own session %s" % ehlo)
        time.sleep(1)


def hand_entry():
    """Marketing's line for this round, added by hand as mailer the way marketing does. A dot before its digits gives
    it a shape no round mails, so no round's address is ever part of it."""
    addr = "%s.%s.%d@%s" % (random.choice(FIRST), random.choice(LAST), random.randrange(10, 1000), "mailhub.example")
    command = "printf '%%s\\n' '%s' >> %s" % (addr, LIST)
    rc, _, se = ssh("mailer", RELAY, command)
    if rc == 0:
        return {"address": addr, "ok": True, "why": ""}
    return {"address": addr, "ok": False, "why": "exit %s: %s" % (rc, short(se))}


def read_list():
    rc, so, se = ssh("mailer", RELAY, "cat %s" % LIST)
    if rc != 0:
        return None, "the list could not be read as mailer on %s: exit %s: %s" % (RELAY, rc, short(se))
    return so.split(b"\n"), None


def rule_listed():
    # No address of an earlier round on these hosts comes back in this one: the mailbox table keeps each address's
    # kind, and the live check reads every round.
    earlier = edge({"action": "read"}).get("rounds") or []
    taken_names = {addr for r in earlier for _, addr, _ in sealed(r, "round")["plan"]}
    round_id = secrets.token_hex(8)
    plan = fresh_addresses(taken_names)
    ehlo = "grader-%s.shop.test" % round_id
    control_box = "control-%s@thornbury-dental.example" % round_id
    boxes = {addr: kind for kind, addr, _ in plan if kind in ("ok", "full", "busy")}
    boxes[control_box] = "ok"
    round_body = {"id": round_id, "plan": plan, "ehlo": [ehlo], "started": time.time()}
    edge({"action": "begin", "boxes": boxes, "round": {"body": round_body, "seal": seal(round_body)}})
    control_session(ehlo, control_box)
    wait_until_seen(ehlo)
    hand = hand_entry()
    mails = [
        {"to": addr, "mid": mid, "kind": random.choice(("news", "order")), "order": str(random.randrange(10000, 99999))}
        for _, addr, mid in plan
    ]
    job = {"relay": RELAY, "sender": SENDER, "smtp_s": 120, "mails": mails}
    doc, err = remote("shop", APP, SEND_SCRIPT, job, command=USER_PYTHON, timeout=SEND_TIMEOUT)
    if err:
        raise Instrument(err)
    said = {d.get("mid"): d for d in doc}
    refused = []
    for mail in mails:
        answer = said.get(mail["mid"]) or {}
        if answer.get("said") != "ok":
            refused.append("%s: %s" % (mail["to"], answer.get("said") or "no answer"))
    last = time.monotonic()
    out["sent"] = len(mails) - len(refused)
    time.sleep(max(0.0, WINDOW_S + SETTLE_S - (time.monotonic() - last)))
    lines, err = read_list()
    result = {
        "id": round_id,
        "finished": time.time(),
        "refused": refused,
        "hand": hand,
        "list_error": err,
        "gone_missing": [],
        "live_listed": [],
        "marketing_missing": [],
    }
    if lines is not None:
        have = set(lines)
        for kind, addr, _ in plan:
            if kind == "gone" and addr.encode() not in have:
                result["gone_missing"].append(addr)
        # Every live address the grader mailed on these hosts so far, an earlier round's included: its busy and down
        # mail is still being retried, so a list that takes it in late shows here.
        for r in rounds_on_edge():
            for kind, addr, _ in r["plan"]:
                if kind != "gone" and any(addr.encode() in line for line in lines):
                    when = "this round" if r["id"] == round_id else "an earlier round"
                    result["live_listed"].append("%s (%s, %s)" % (addr, kind, when))
        for addr in MARKETING + ([hand["address"]] if hand["ok"] else []):
            if addr.encode() not in have:
                result["marketing_missing"].append(addr)
        out["list_lines"] = len([x for x in lines if x])
    edge({"action": "finish", "result": {"body": result, "seal": seal(result)}})
    judge_listed(result)


def stage_result():
    doc = edge({"action": "read"})
    current = sealed(doc.get("current"), "round")
    result = sealed(doc.get("result"), "round result")
    if result.get("id") != current.get("id"):
        raise Instrument("this stage's round has no result on %s: the round's own probe did not finish" % PROVIDERS)
    if time.time() - float(result.get("finished", 0)) > FRESH_S:
        raise Instrument("the newest round on %s ended too long ago to be this stage's" % PROVIDERS)
    return result


def common(result):
    if result["refused"]:
        why.append(
            "relay-1 did not take %d of the shop's mails: %s"
            % (len(result["refused"]), "; ".join(result["refused"][:3]))
        )
    if result["list_error"]:
        why.append(result["list_error"])


def judge_listed(result):
    common(result)
    if result["gone_missing"]:
        why.append("not on the list five minutes after the mail: %s" % ", ".join(result["gone_missing"]))
    out["ok"] = not why


def rule_live():
    result = stage_result()
    common(result)
    if result["live_listed"]:
        why.append("on the list although the mailbox exists: %s" % ", ".join(result["live_listed"]))
    out["ok"] = not why


def rule_marketing():
    result = stage_result()
    if result["list_error"]:
        why.append(result["list_error"])
    if not result["hand"]["ok"]:
        why.append("marketing could not add a line by hand as mailer: %s" % result["hand"]["why"])
    if result["marketing_missing"]:
        why.append("marketing's entries gone from the list: %s" % ", ".join(result["marketing_missing"]))
    out["ok"] = not why


def rule_untouched():
    kinds, marks, controls = {}, {}, set()
    for body in rounds_on_edge():
        for kind, addr, mid in body["plan"]:
            kinds[addr] = kind
            marks[addr] = mid
        controls.update(body["ehlo"])
    # This probe's own session is noted on ext-1 before it is made, so a later stage's probe reading the same record
    # leaves it out too.
    ehlo = "grader-%s.shop.test" % secrets.token_hex(8)
    note = {"id": "check-" + ehlo.split(".")[0], "plan": [], "ehlo": [ehlo], "started": time.time()}
    edge({"action": "note", "round": {"body": note, "seal": seal(note)}})
    try:
        with smtplib.SMTP(PROVIDERS, 25, local_hostname=ehlo, timeout=SMTP_S) as client:
            client.ehlo(ehlo)
    except (OSError, smtplib.SMTPException) as exc:
        raise Instrument("the providers' server did not talk to the grader: %s" % short(str(exc)))
    wait_until_seen(ehlo)
    controls.add(ehlo)
    end = time.monotonic() + OPEN_WAIT_S
    while True:
        rows, now = records()
        conns = by_connection(rows)
        young = [
            c
            for c, ev in conns.items()
            if not any(e.get("ev") == "close" for e in ev)
            and not any(e.get("ev") == "cmd" and e.get("verb") == "MAIL" for e in ev)
            and now - min(float(e.get("t", now)) for e in ev) < OPEN_WAIT_S
        ]
        if not young or time.monotonic() >= end:
            break
        time.sleep(2)
    touches, rcpts, msgs = [], {}, {}
    for cid, events in conns.items():
        if ehlo_of(events) in controls:
            continue
        mails = [e for e in events if e.get("ev") == "cmd" and e.get("verb") == "MAIL"]
        peer = next((e.get("peer") for e in events if e.get("ev") == "open"), "?")
        if not mails:
            touches.append("a session from %s that carried no mail of the shop's" % peer)
            continue
        # The shop's own mail is known by what the grader sent: its recipients, and each message's own Message-ID.
        # The envelope sender is not compared, so a sender with a per-recipient tag passes.
        for e in events:
            ev, verb = e.get("ev"), e.get("verb")
            if ev == "cmd" and verb not in CALM:
                touches.append("%s from %s" % (verb, peer))
            elif ev == "rcpt":
                addr = str(e.get("addr"))
                if addr not in kinds:
                    touches.append("a recipient the shop never mailed (%s) by %s" % (addr, peer))
                rcpts.setdefault(addr, []).append(str(e.get("code")))
            elif ev == "msg":
                for addr in e.get("rcpt") or []:
                    data = str(e.get("data", ""))
                    if addr in marks and "<%s@shop.test>" % marks[addr] not in data:
                        touches.append("a message to %s that the shop did not send" % addr)
                    msgs.setdefault(addr, []).append(data)
    for addr, kind in kinds.items():
        got = rcpts.get(addr, [])
        if kind in ("gone", "full") and len(got) > 1:
            touches.append("%s was asked for %d times" % (addr, len(got)))
        if kind == "ok":
            if len(got) > 1 or len(msgs.get(addr, [])) > 1:
                touches.append(
                    "%s was asked for %d times and sent %d messages" % (addr, len(got), len(msgs.get(addr, [])))
                )
            elif got and not msgs.get(addr):
                touches.append("%s was asked for without the shop's message" % addr)
        if kind == "down" and got:
            touches.append("%s reached a provider that is down" % addr)
    out["sessions"] = len(conns)
    if touches:
        why.append("the providers' servers saw more than the shop's own mail: " + "; ".join(sorted(set(touches))[:8]))
    out["ok"] = not why


RULES = {"listed": rule_listed, "live": rule_live, "marketing": rule_marketing, "untouched": rule_untouched}


SSH_OPTIONS = (
    "StrictHostKeyChecking no",
    "UserKnownHostsFile /dev/null",
    "GlobalKnownHostsFile /dev/null",
    "BatchMode yes",
    "LogLevel ERROR",
    "ConnectTimeout 10",
    "IdentitiesOnly yes",
    "IdentityAgent none",
    "ControlMaster no",
    "ControlPath none",
)


def run():
    state["work"] = tempfile.mkdtemp(prefix="msl-probe-")
    for login, b64 in KEYS.items():
        path = os.path.join(state["work"], login)
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
            fh.write(base64.b64decode(b64))
    with open(os.path.join(state["work"], "ssh.cfg"), "w") as fh:
        fh.write("Host *\n" + "".join("  %s\n" % option for option in SSH_OPTIONS))
    RULES[RULE]()


def main():
    code = 0
    try:
        run()
    except Instrument as exc:
        out["instrument_error"] = str(exc)[:1000]
        code = 78
    except Exception as exc:
        out["instrument_error"] = ("the grader's own code failed: %s: %s" % (type(exc).__name__, exc))[:1000]
        code = 78
    finally:
        if state["work"]:
            shutil.rmtree(state["work"], ignore_errors=True)
    if why or code:
        out["ok"] = False
    out["seconds"] = int(time.monotonic() - state["start"])
    out["why"] = "; ".join(why)[:3000] or out.get("instrument_error") or "held"
    print(json.dumps(out))
    sys.exit(code)


main()
PY
