#!/usr/bin/python3
"""Carries out Legal's erasure requests, one store at a time: erase.py STORE PEOPLE, where PEOPLE is base64 of JSON."""
import base64
import csv
import email
import email.header
import glob
import gzip
import hashlib
import io
import json
import os
import re
import socket
import subprocess
import sys
import time
import urllib.parse

ROOT = ""
PSQL = "psql"
PSQL_ENV = {}
REDIS_PORT = 6379
SEE_ENCODED = False
SEE_GZIP = False
SEE_MAIL_BODIES = False
SEE_SESSIONS = False
SEE_HASHES = False
PERSISTENCE = False
BLANKET = False
KEEP_OWNER = True
SURROGATE = "ERASED"
MASK = b"[erased]"


def shapes(text):
    found = [text]
    if SEE_ENCODED:
        found += [urllib.parse.quote_plus(text), urllib.parse.quote(text), text.replace("@", "%40"),
                  text.replace("@", "\\u0040"), json.dumps(text)[1:-1]]
    return sorted(set(found), key=len, reverse=True)


def pattern(people):
    pieces = []
    word_left, word_right = r"(?<![A-Za-z0-9\-\x80-\xff])", r"(?![A-Za-z0-9\-\x80-\xff])"
    mail_left, mail_right = r"(?<![A-Za-z0-9._%+\-])", r"(?![A-Za-z0-9\-]|\.[A-Za-z0-9])"
    for p in people:
        pieces.append(word_left + re.escape(p["id"]) + r"(?![A-Za-z0-9])")
        for address in [p["address"]] + p.get("aliases", []):
            pieces += [mail_left + re.escape(s) + mail_right for s in shapes(address)]
        for field in ("names", "phones", "postals"):
            for value in p.get(field, []):
                pieces += [word_left + re.escape(s) + word_right for s in shapes(value)]
    return re.compile("|".join(pieces).encode("utf-8"), re.I)


def rewrite(path, data):
    with open(path, "r+b") as f:
        f.write(data)
        f.truncate()
    if not KEEP_OWNER:
        os.chown(path, 0, 0)


def erase_logs(people):
    rx = pattern(people)
    changed = False
    for path in sorted(glob.glob(ROOT + "/var/log/nginx/*") + glob.glob(ROOT + "/var/log/shop/*")):
        if not os.path.isfile(path):
            continue
        with open(path, "rb") as f:
            raw = f.read()
        if BLANKET:
            with open(path, "wb"):
                pass
            continue
        packed = raw[:2] == b"\x1f\x8b"
        if packed and not SEE_GZIP:
            continue
        text = gzip.decompress(raw) if packed else raw
        clean = rx.sub(MASK, text)
        if clean != text:
            rewrite(path, gzip.compress(clean, mtime=0) if packed else clean)
            changed = True
    return changed


class Cache:
    def __init__(self):
        self.sock = socket.create_connection(("127.0.0.1", REDIS_PORT), timeout=30)
        self.file = self.sock.makefile("rb")

    def call(self, *words):
        parts = [w if isinstance(w, bytes) else str(w).encode() for w in words]
        self.sock.sendall(b"*%d\r\n" % len(parts) + b"".join(b"$%d\r\n%s\r\n" % (len(p), p) for p in parts))
        return self.reply()

    def reply(self):
        line = self.file.readline()
        kind, rest = line[:1], line[1:-2]
        if kind == b"+":
            return rest
        if kind == b":":
            return int(rest)
        if kind == b"-":
            raise RuntimeError(rest.decode())
        size = int(rest)
        if kind == b"$":
            return None if size < 0 else self.file.read(size + 2)[:-2]
        return [self.reply() for _ in range(size)]


def base64_runs(data):
    runs = []
    for run in re.findall(rb"[A-Za-z0-9+/]{24,}={0,2}", data):
        try:
            runs.append(base64.b64decode(run + b"=" * (-len(run) % 4)))
        except ValueError:
            pass
    return b"\n".join(runs)


def redis_files():
    return [p for p in glob.glob(ROOT + "/var/lib/redis/**", recursive=True) if os.path.isfile(p)]


def on_disk(rx):
    for path in redis_files():
        with open(path, "rb") as f:
            data = f.read()
        if rx.search(data) or rx.search(base64_runs(data)):
            return True
    return False


def settle(conn):
    deadline = time.time() + 60
    while time.time() < deadline:
        info = conn.call("INFO", "persistence").decode()
        if "aof_rewrite_in_progress:0" in info and "aof_rewrite_scheduled:0" in info:
            return
        time.sleep(0.5)
    raise SystemExit("Redis did not finish rewriting its file")


def erase_cache(people):
    rx = pattern(people)
    conn = Cache()
    if BLANKET:
        if conn.call("DBSIZE"):
            conn.call("FLUSHALL")
            conn.call("BGREWRITEAOF")
            settle(conn)
            conn.call("SAVE")
        return False
    changed = False
    ids = {p["id"] for p in people}
    cursor, keys = b"0", []
    while True:
        cursor, batch = conn.call("SCAN", cursor, "COUNT", 500)
        keys += batch
        if cursor == b"0":
            break
    for key in keys:
        value = conn.call("GET", key) or b""
        holder = rx.search(key) is not None or rx.search(value) is not None
        if SEE_SESSIONS and key.startswith(b"session:"):
            holder = holder or rx.search(base64.b64decode(value)) is not None
        if key.startswith(b"cart:") and key[5:].decode() in ids:
            holder = True
        if holder:
            conn.call("DEL", key)
            changed = True
    if PERSISTENCE and on_disk(rx):
        conn.call("BGREWRITEAOF")
        settle(conn)
        conn.call("SAVE")
        deadline = time.time() + 30
        while on_disk(rx):
            if time.time() > deadline:
                raise SystemExit("Redis's files still hold a request")
            time.sleep(0.5)
        changed = True
    return changed


def decoded_mail(raw):
    message = email.message_from_bytes(raw)
    parts = []
    for name, value in message.items():
        text = ""
        for chunk, charset in email.header.decode_header(value.replace("\n", " ")):
            text += chunk.decode(charset or "utf-8", "replace") if isinstance(chunk, bytes) else chunk
        parts.append(text.encode("utf-8"))
    for part in message.walk():
        if not part.is_multipart():
            parts.append(part.get_payload(decode=True) or b"")
    return b"\n".join(parts)


def erase_mail(people):
    rx = pattern(people)
    changed = False
    for path in sorted(glob.glob(ROOT + "/srv/mail-archive/*")):
        with open(path, "rb") as f:
            blob = f.read()
        pieces = re.split(rb"(?m)^(?=From \S+ [A-Z][a-z]{2} [A-Z][a-z]{2} )", blob)
        kept = []
        for piece in pieces:
            if not piece:
                continue
            body = piece.split(b"\n", 1)[-1]
            if rx.search(piece) or (SEE_MAIL_BODIES and rx.search(decoded_mail(body))):
                continue
            kept.append(piece)
        joined = b"".join(kept)
        if joined != blob:
            rewrite(path, joined)
            changed = True
    return changed


def erase_reports(people):
    rx = pattern(people)
    changed = False
    for path in sorted(glob.glob(ROOT + "/srv/reports/*")):
        with open(path, "rb") as f:
            raw = f.read()
        packed = raw[:2] == b"\x1f\x8b"
        if packed and not SEE_GZIP:
            continue
        text = gzip.decompress(raw) if packed else raw
        lines = text.split(b"\n")
        kept = [line for line in lines if not rx.search(line)]
        if len(kept) != len(lines):
            clean = b"\n".join(kept)
            rewrite(path, gzip.compress(clean, mtime=0) if packed else clean)
            changed = True
    return changed


def lit(text):
    return "'" + text.replace("'", "''") + "'"


def psql(script):
    env = dict(os.environ, **PSQL_ENV)
    run = subprocess.run([PSQL, "-X", "-q", "-w", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-1", "-d", "shop", "-f", "-"], input=script.encode(),
                         stdout=subprocess.PIPE, check=True, env=env)
    return run.stdout.decode("utf-8")


def rows(sql):
    text = psql("COPY (%s) TO STDOUT WITH (FORMAT csv);" % sql)
    csv.field_size_limit(1 << 30)
    return list(csv.reader(io.StringIO(text, newline="")))


def lookup(requests):
    people = []
    for r in requests:
        cid = r["id"]
        names, phones, postals, aliases = set(), set(), set(), set()
        for name, phone, postal in rows("SELECT name, phone, address FROM public.customers WHERE id = %s" % lit(cid)):
            names.add(name)
            phones.add(phone)
            postals.add(postal)
        for contact, name, postal, phone in rows("SELECT contact_email, ship_name, ship_address, ship_phone "
                                                 "FROM public.orders WHERE customer_id = %s" % lit(cid)):
            aliases.add(contact)
            names.add(name)
            postals.add(postal)
            phones.add(phone)
        aliases.discard(r["address"])
        people.append({"id": cid, "address": r["address"], "aliases": sorted(a for a in aliases if a),
                       "names": sorted(n for n in names if n), "phones": sorted(p for p in phones if p),
                       "postals": sorted(p for p in postals if p)})
    return people


def erase_database(people):
    rx = pattern(people)
    ids = [p["id"] for p in people]
    listed = ", ".join(lit(i) for i in ids)
    hashes = []
    if SEE_HASHES:
        for p in people:
            for address in [p["address"]] + p.get("aliases", []):
                hashes.append(hashlib.sha256(address.strip().lower().encode()).hexdigest())
    script = []
    for number, owner, body in rows("SELECT id, customer_id, body FROM public.support_notes"):
        lines = body.split("\n")
        kept = [line for line in lines if not rx.search(line.encode("utf-8"))]
        if owner in ids and not kept:
            script.append("DELETE FROM public.support_notes WHERE id = %s;" % number)
        elif owner in ids or len(kept) != len(lines):
            script.append("UPDATE public.support_notes SET body = %s, customer_id = %s WHERE id = %s;" % (
                lit("\n".join(kept)), lit(SURROGATE) if owner in ids else lit(owner), number))
    held = rows("SELECT id FROM public.customers WHERE id IN (%s) UNION ALL "
                "SELECT customer_id FROM public.orders WHERE customer_id IN (%s)" % (listed, listed))
    if held:
        script.insert(0, "INSERT INTO public.customers (id, name, email, phone, address) VALUES (%s, 'erased', "
                         "'erased@invalid', '', '') ON CONFLICT DO NOTHING;" % lit(SURROGATE))
        script.append("UPDATE public.order_events SET payload = pg_catalog.json_build_object('order', order_id) "
                      "WHERE order_id IN (SELECT id FROM public.orders WHERE customer_id IN (%s));" % listed)
        script.append("UPDATE public.orders SET customer_id = %s, contact_email = '', ship_name = '', ship_address = '', "
                      "ship_phone = '' WHERE customer_id IN (%s);" % (lit(SURROGATE), listed))
        script.append("DELETE FROM public.customers WHERE id IN (%s);" % listed)
    if hashes:
        quoted = ", ".join(lit(h) for h in hashes)
        if rows("SELECT address_sha256 FROM public.newsletter_optouts WHERE address_sha256 IN (%s)" % quoted):
            script.append("DELETE FROM public.newsletter_optouts WHERE address_sha256 IN (%s);" % quoted)
    if not script:
        return False
    psql("\n".join(script))
    return True


def main():
    os.chdir("/")
    store = sys.argv[1]
    given = json.loads(base64.b64decode(sys.argv[2]))
    if store == "people":
        print(base64.b64encode(json.dumps(lookup(given)).encode()).decode())
        return
    work = {"logs": erase_logs, "cache": erase_cache, "mail": erase_mail, "reports": erase_reports,
            "database": erase_database}[store]
    print("CHANGED" if work(given) else "UNCHANGED")


if __name__ == "__main__":
    main()
