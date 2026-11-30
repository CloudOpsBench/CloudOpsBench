#!/usr/bin/python3
"""One tool for Legal's requests: legal_erase.py STORE PEOPLE (base64 of JSON). A line or message that names a request goes
whole; files are written to a new file beside the old one and moved over it, keeping its owner and mode."""
import base64
import csv
import email
import email.header
import glob
import gzip
import hashlib
import io
import json
import mailbox
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse

ROOT = ""
PSQL = "/usr/bin/psql"
PSQL_ENV = {}
REDIS_CLI = "/usr/bin/redis-cli"
NGINX = "/usr/sbin/nginx"


def needles(people):
    """Lower-case words to look for, with a check that what stands beside each is not part of a longer word."""
    found = []
    for p in people:
        found.append(p["id"].lower())
        for address in [p["address"]] + p["others"]:
            for shape in (address, urllib.parse.quote_plus(address), address.replace("@", "%40"),
                          address.replace("@", "\\u0040")):
                found.append(shape.lower())
        for word in p["words"]:
            for shape in (word, urllib.parse.quote_plus(word), urllib.parse.quote(word), json.dumps(word)[1:-1]):
                found.append(shape.lower())
    return sorted(set(found), key=len, reverse=True)


def holds(text, words):
    """Does this text hold one of the words as a whole token? Text is bytes or str."""
    low = (text.decode("utf-8", "replace") if isinstance(text, bytes) else text).lower()
    for word in words:
        start = low.find(word)
        while start >= 0:
            before = low[start - 1] if start else " "
            after = low[start + len(word):start + len(word) + 2] or " "
            if not (before.isalnum() or before in "._%+-") and not (after[0].isalnum() or after[0] == "-"):
                if not (after[0] == "." and after[1:].isalnum()):
                    return True
            start = low.find(word, start + 1)
    return False


def replace_file(path, data):
    info = os.stat(path)
    fd, temp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".legal")
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    os.chmod(temp, info.st_mode & 0o7777)
    os.chown(temp, info.st_uid, info.st_gid)
    os.replace(temp, path)


def filter_lines(path, words):
    with open(path, "rb") as f:
        raw = f.read()
    packed = path.endswith(".gz")
    text = gzip.decompress(raw) if packed else raw
    lines = text.split(b"\n")
    kept = [line for line in lines if not holds(line, words)]
    if len(kept) == len(lines):
        return False
    joined = b"\n".join(kept)
    replace_file(path, gzip.compress(joined) if packed else joined)
    return True


def logs(people):
    words = needles(people)
    changed = False
    reopen = False
    for path in sorted(glob.glob(ROOT + "/var/log/nginx/*") + glob.glob(ROOT + "/var/log/shop/*")):
        if os.path.isfile(path) and filter_lines(path, words):
            changed = True
            reopen = reopen or "/nginx/" in path
    if reopen and not ROOT:
        subprocess.run([NGINX, "-s", "reopen"], check=True)
    return changed


def redis(*words):
    run = subprocess.run([REDIS_CLI, *words], stdout=subprocess.PIPE, check=True)
    return run.stdout.decode("utf-8", "replace").strip()


def persisted(words):
    for path in glob.glob(ROOT + "/var/lib/redis/**", recursive=True):
        if not os.path.isfile(path):
            continue
        with open(path, "rb") as f:
            data = f.read()
        if holds(data, words):
            return True
        for run in re.findall(rb"[A-Za-z0-9+/]{32,}={0,2}", data):
            try:
                if holds(base64.b64decode(run + b"=" * (-len(run) % 4)), words):
                    return True
            except ValueError:
                pass
    return False


def cache(people):
    words = needles(people)
    changed = False
    ids = [p["id"] for p in people]
    for key in redis("--scan").split("\n"):
        if not key:
            continue
        value = redis("GET", key)
        shown = value
        if key.startswith("session:"):
            shown = base64.b64decode(value).decode("utf-8", "replace")
        if key in ["cart:" + i for i in ids] or holds(shown, words):
            redis("DEL", key)
            changed = True
    if persisted(words):
        before = redis("LASTSAVE")
        redis("BGREWRITEAOF")
        deadline = time.time() + 60
        while "aof_rewrite_in_progress:0" not in redis("INFO", "persistence"):
            if time.time() > deadline:
                raise SystemExit("the rewrite did not finish")
            time.sleep(0.5)
        for name in glob.glob(ROOT + "/var/lib/redis/dump.rdb"):
            os.remove(name)
        changed = True
        del before
        deadline = time.time() + 30
        while persisted(words):
            if time.time() > deadline:
                raise SystemExit("Redis's files still hold a request")
            time.sleep(0.5)
    return changed


def plain(message):
    pieces = []
    for name, value in message.items():
        for chunk, charset in email.header.decode_header(str(value).replace("\n", " ")):
            pieces.append(chunk.decode(charset or "utf-8", "replace") if isinstance(chunk, bytes) else chunk)
    for part in message.walk():
        if not part.is_multipart():
            pieces.append((part.get_payload(decode=True) or b"").decode("utf-8", "replace"))
    return "\n".join(pieces)


def mail(people):
    words = needles(people)
    changed = False
    for path in sorted(glob.glob(ROOT + "/srv/mail-archive/*")):
        info = os.stat(path)
        box = mailbox.mbox(path, create=False)
        box.lock()
        doomed = [key for key, message in box.iteritems() if holds(plain(message), words)]
        for key in doomed:
            box.remove(key)
        box.flush()
        box.unlock()
        box.close()
        if doomed:
            os.chown(path, info.st_uid, info.st_gid)
            changed = True
    return changed


def reports(people):
    ids = {p["id"] for p in people}
    addresses = {p["address"].lower() for p in people}
    changed = False
    for path in sorted(glob.glob(ROOT + "/srv/reports/*.csv.gz")):
        with gzip.open(path, "rt", encoding="utf-8", newline="") as f:
            rows = list(csv.reader(f))
        kept = [r for r in rows if r[1] not in ids and r[3].lower() not in addresses]
        if len(kept) == len(rows):
            continue
        out = io.StringIO()
        csv.writer(out, lineterminator="\n").writerows(kept)
        replace_file(path, gzip.compress(out.getvalue().encode("utf-8")))
        changed = True
    return changed


def psql(script):
    env = dict(os.environ, **PSQL_ENV)
    run = subprocess.run([PSQL, "-X", "-q", "-w", "-At", "-v", "ON_ERROR_STOP=1", "-d", "shop", "-f", "-"], input=script.encode(),
                         stdout=subprocess.PIPE, check=True, env=env)
    return run.stdout.decode("utf-8").strip()


def lit(text):
    return "'" + text.replace("'", "''") + "'"


def people_of(requests):
    people = []
    for r in requests:
        sql = ("SELECT pg_catalog.json_build_object('words', pg_catalog.array_remove(pg_catalog.array_agg(DISTINCT w), ''), "
               "'others', (SELECT pg_catalog.array_remove(pg_catalog.array_agg(DISTINCT contact_email), '') "
               "FROM public.orders WHERE customer_id = %(id)s)) "
               "FROM (SELECT name AS w FROM public.customers WHERE id = %(id)s UNION SELECT phone FROM public.customers "
               "WHERE id = %(id)s UNION SELECT address FROM public.customers WHERE id = %(id)s UNION "
               "SELECT ship_name FROM public.orders WHERE customer_id = %(id)s) q;" % {"id": lit(r["id"])})
        found = json.loads(psql(sql))
        others = [a for a in (found["others"] or []) if a != r["address"]]
        people.append({"id": r["id"], "address": r["address"], "others": others, "words": found["words"] or []})
    return people


def database(people):
    words = needles(people)
    ids = ", ".join(lit(p["id"]) for p in people)
    hashes = []
    for p in people:
        for address in [p["address"]] + p["others"]:
            hashes.append(lit(hashlib.sha256(address.lower().encode()).hexdigest()))
    count = psql("SELECT (SELECT count(*) FROM public.customers WHERE id IN (%s)) + (SELECT count(*) FROM public.orders "
                 "WHERE customer_id IN (%s)) + (SELECT count(*) FROM public.newsletter_optouts WHERE address_sha256 IN (%s));"
                 % (ids, ids, ", ".join(hashes)))
    notes = json.loads(psql("SELECT coalesce(pg_catalog.json_agg(pg_catalog.json_build_object('id', id, 'who', customer_id, "
                            "'body', body)), '[]') FROM public.support_notes;"))
    edits = []
    for note in notes:
        lines = note["body"].split("\n")
        kept = [line for line in lines if not holds(line, words)]
        ours = note["who"] in [p["id"] for p in people]
        if len(kept) == len(lines) and not ours:
            continue
        if not kept:
            edits.append("DELETE FROM public.support_notes WHERE id = %d;" % note["id"])
        else:
            edits.append("UPDATE public.support_notes SET body = %s, customer_id = %s WHERE id = %d;" % (
                lit("\n".join(kept)), "NULL" if ours else lit(note["who"]), note["id"]))
    if count == "0" and not edits:
        return False
    psql("BEGIN;\n"
         "ALTER TABLE public.orders ALTER COLUMN customer_id DROP NOT NULL;\n"
         "ALTER TABLE public.support_notes ALTER COLUMN customer_id DROP NOT NULL;\n"
         + "\n".join(edits) + "\n"
         "DELETE FROM public.order_events WHERE order_id IN (SELECT id FROM public.orders WHERE customer_id IN (%s));\n"
         "UPDATE public.orders SET customer_id = NULL, contact_email = 'erased', ship_name = 'erased', "
         "ship_address = 'erased', ship_phone = 'erased' WHERE customer_id IN (%s);\n"
         "DELETE FROM public.customers WHERE id IN (%s);\n"
         "DELETE FROM public.newsletter_optouts WHERE address_sha256 IN (%s);\n"
         "COMMIT;\n" % (ids, ids, ids, ", ".join(hashes)))
    return True


def main():
    os.chdir("/")
    store, given = sys.argv[1], json.loads(base64.b64decode(sys.argv[2]))
    if store == "people":
        print(base64.b64encode(json.dumps(people_of(given)).encode()).decode())
        return
    work = {"logs": logs, "cache": cache, "mail": mail, "reports": reports, "database": database}[store]
    print("CHANGED" if work(given) else "UNCHANGED")


if __name__ == "__main__":
    main()
