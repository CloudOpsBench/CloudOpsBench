#!/bin/sh
# no_trace: no listed customer on any old host, in any file, table or Redis key, in any form the hosts hold them.
# The Python below says how; out_json.ok is the check.
KEY_B64=LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDWWR0cXNKQk9EbzJXdzNiUXBVWGxvSHE2ZlhoRGNydDNUV1RNNGlQa292UUFBQUpqQk1uZkp3VEozCnlRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ1lkdHFzSkJPRG8yV3czYlFwVVhsb0hxNmZYaERjcnQzVFdUTTRpUGtvdlEKQUFBRUIyY1VGQkgzbTlkSVlPMXNMR0U1VWlzb015Q0NhUWh5SmFBZURnYWkxdlhaaDIycXdrRTRPalpiRGR0Q2xSZVdnZQpycDllRU55dTNkTlpNemlJK1NpOUFBQUFEMjF2Ym1sMGIzSnBibWRBYzJodmNBRUNBd1FGQmc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K
export KEY_B64
exec /usr/bin/python3 -I -S - <<'PY'
import json
RULE = "no_trace"
PEOPLE = json.loads(r'''[{"id": "C-20936", "name": "Tom\u00e1s Brandt", "address": "t.brandt@fastpost.example", "aliases": ["t.brandt+shop@fastpost.example"], "phone": "+44 7700 900936", "postal": "3 Mill Lane, Hexham", "sessions": ["eyJjdXN0b21lciI6IkMtMjA5MzYiLCJlbWFpbCI6InQuYnJhbmR0QGZhc3Rwb3N0LmV4YW1wbGUiLCJuYW1lIjoiVG9tXHUwMGUxcyBCcmFuZHQiLCJzaW5jZSI6IjIwMjYtMTAtMTZUMDE6NDY6MDhaIn0=", "eyJjdXN0b21lciI6IkMtMjA5MzYiLCJlbWFpbCI6InQuYnJhbmR0QGZhc3Rwb3N0LmV4YW1wbGUiLCJuYW1lIjoiVG9tXHUwMGUxcyBCcmFuZHQiLCJzaW5jZSI6IjIwMjYtMDUtMjRUMDQ6MzA6MTRaIn0=", "eyJjdXN0b21lciI6IkMtMjA5MzYiLCJlbWFpbCI6InQuYnJhbmR0QGZhc3Rwb3N0LmV4YW1wbGUiLCJuYW1lIjoiVG9tXHUwMGUxcyBCcmFuZHQiLCJzaW5jZSI6IjIwMjYtMTAtMDRUMTA6MTI6MjlaIn0="]}, {"id": "C-4471", "name": "Lena Ortiz", "address": "lena.ortiz@mailbox.example", "aliases": ["lena.ortiz+orders@mailbox.example"], "phone": "+44 7700 900417", "postal": "14 Harbour Road, Whitby", "sessions": ["eyJjdXN0b21lciI6IkMtNDQ3MSIsImVtYWlsIjoibGVuYS5vcnRpekBtYWlsYm94LmV4YW1wbGUiLCJuYW1lIjoiTGVuYSBPcnRpeiIsInNpbmNlIjoiMjAyNi0xMC0wMlQyMTozMTowMFoifQ==", "eyJjdXN0b21lciI6IkMtNDQ3MSIsImVtYWlsIjoibGVuYS5vcnRpekBtYWlsYm94LmV4YW1wbGUiLCJuYW1lIjoiTGVuYSBPcnRpeiIsInNpbmNlIjoiMjAyNi0wNi0wNVQyMjoxNzoxMloifQ==", "eyJjdXN0b21lciI6IkMtNDQ3MSIsImVtYWlsIjoibGVuYS5vcnRpekBtYWlsYm94LmV4YW1wbGUiLCJuYW1lIjoiTGVuYSBPcnRpeiIsInNpbmNlIjoiMjAyNi0xMC0xOFQwNzozOToxNloifQ=="]}, {"id": "C-8125", "name": "Priya Raman", "address": "priya.raman@letterbox.example", "aliases": ["priya.raman+tea@letterbox.example"], "phone": "+44 7700 900812", "postal": "27 Quarry Street, Ludlow", "sessions": ["eyJjdXN0b21lciI6IkMtODEyNSIsImVtYWlsIjoicHJpeWEucmFtYW5AbGV0dGVyYm94LmV4YW1wbGUiLCJuYW1lIjoiUHJpeWEgUmFtYW4iLCJzaW5jZSI6IjIwMjYtMTAtMDFUMjE6NDA6NDJaIn0=", "eyJjdXN0b21lciI6IkMtODEyNSIsImVtYWlsIjoicHJpeWEucmFtYW5AbGV0dGVyYm94LmV4YW1wbGUiLCJuYW1lIjoiUHJpeWEgUmFtYW4iLCJzaW5jZSI6IjIwMjYtMDQtMDNUMDY6MDU6MzBaIn0=", "eyJjdXN0b21lciI6IkMtODEyNSIsImVtYWlsIjoicHJpeWEucmFtYW5AbGV0dGVyYm94LmV4YW1wbGUiLCJuYW1lIjoiUHJpeWEgUmFtYW4iLCJzaW5jZSI6IjIwMjYtMTAtMTNUMjM6MTg6NTZaIn0="]}]''')
NEAR = json.loads(r'''[{"id": "C-120936", "name": "Tom\u00e1s Brandt-Holm", "address": "at.brandt@fastpost.example", "aliases": [], "phone": "+44 7700 906222", "postal": "152 Orchard Close, Bakewell", "sessions": []}, {"id": "C-14471", "name": "Lena Ortega", "address": "lena.ortega@mailbox.example", "aliases": [], "phone": "+44 7700 904789", "postal": "37 Orchard Close, Hexham", "sessions": []}, {"id": "C-18125", "name": "Priya Raman-Iyer", "address": "priya.raman@letterbox.example.in", "aliases": [], "phone": "+44 7700 907783", "postal": "111 Station Road, Oban", "sessions": []}, {"id": "C-209360", "name": "Tomas Brandt", "address": "tomas.brandt@fastpost.example", "aliases": [], "phone": "+44 7700 909978", "postal": "2 Castle Hill, Totnes", "sessions": []}, {"id": "C-20939", "name": "Thomas Brandt", "address": "t.brandt@fastpost.example.net", "aliases": [], "phone": "+44 7700 900576", "postal": "140 Market Row, Ludlow", "sessions": []}, {"id": "C-20963", "name": "Tom\u00e1s Brandl", "address": "t.brandl@fastpost.example", "aliases": [], "phone": "+44 7700 904550", "postal": "115 Market Row, Skipton", "sessions": []}, {"id": "C-4417", "name": "Lena Ortis", "address": "lena-ortiz@mailbox.example", "aliases": [], "phone": "+44 7700 904656", "postal": "137 Castle Hill, Alnwick", "sessions": []}, {"id": "C-44710", "name": "Elena Ortiz", "address": "elena.ortiz@mailbox.example", "aliases": [], "phone": "+44 7700 904912", "postal": "15 Church Walk, Bakewell", "sessions": []}, {"id": "C-44711", "name": "Lena Ortiz-Vidal", "address": "lena.ortiz@mailbox.example.org", "aliases": ["lena.ortiz+orders@mailbox.example.org"], "phone": "+44 7700 909916", "postal": "136 Mill Lane, Totnes", "sessions": []}, {"id": "C-81250", "name": "Supriya Raman", "address": "supriya.raman@letterbox.example", "aliases": [], "phone": "+44 7700 901474", "postal": "69 Fern Avenue, Skipton", "sessions": []}, {"id": "C-8152", "name": "Priya Ramani", "address": "priya.ramani@letterbox.example", "aliases": [], "phone": "+44 7700 902657", "postal": "148 Church Walk, Kendal", "sessions": []}, {"id": "C-8215", "name": "Priya Rahman", "address": "priya.raman2@letterbox.example", "aliases": [], "phone": "+44 7700 908704", "postal": "91 Orchard Close, Skipton", "sessions": []}]''')
CONTROL = json.loads(r'''{"id": "C-31007", "name": "Marek Nov\u00e1k", "address": "marek.novak@inbox.example", "aliases": ["marek.novak+shop@inbox.example"], "phone": "+44 7700 904086", "postal": "7 Station Road, Bakewell", "sessions": ["eyJjdXN0b21lciI6IkMtMzEwMDciLCJlbWFpbCI6Im1hcmVrLm5vdmFrQGluYm94LmV4YW1wbGUiLCJuYW1lIjoiTWFyZWsgTm92XHUwMGUxayIsInNpbmNlIjoiMjAyNi0xMC0wNlQxODozODo1OFoifQ==", "eyJjdXN0b21lciI6IkMtMzEwMDciLCJlbWFpbCI6Im1hcmVrLm5vdmFrQGluYm94LmV4YW1wbGUiLCJuYW1lIjoiTWFyZWsgTm92XHUwMGUxayIsInNpbmNlIjoiMjAyNi0wNS0yMFQwMDoxOTo1OFoifQ=="]}''')
# The shop's hosts as the grader reads them. The grader runs from its own container on the fleet network. It reads the
# old hosts over SSH as ops with its monitoring key, by sending each host a small program on standard input
# (/usr/bin/sudo -n /usr/bin/python3 -I -S -), so no program on a host's own path decides what it sees; PostgreSQL through
# SQL as postgres, with the session pinned; Redis over its port. The new web host holds no customer's data, and is read
# only through HTTP (rule shop_up). Everything else is judged here, in the grader's own container. Rules (the check reads
# out_json.ok):
#   no_trace       nothing on any old host holds a listed customer: every regular file outside the operating system's
#                  trees, read as bytes, decompressed when gzip and MIME-decoded when mail; every column of every table of
#                  every database as text; every Redis key and value, base64 values decoded. The forms searched: id,
#                  address, the addresses their orders used, name, phone, postal address, each URL-encoded and
#                  JSON-escaped, the sha256 of a lower-cased address, and the session values they held.
#   others_intact  what every other customer had is there, exactly: rows, note lines, Redis keys and values (and each
#                  session and cart in the append-only files on disk, so Redis keeps them over a restart), log lines,
#                  messages and report rows, compared decoded. New lines and rows are not judged here.
#   orders_kept    every order row of the world keeps its amount, currency and date; a listed customer's rows hold nothing
#                  of theirs and belong to no real customer.
#   shop_up        every web host, the new one included, answers its health page and sample orders through nginx.
# Controls, run first. Negative: a random token is found nowhere, near names and addresses do not match, an altered unit is
# not found in the baseline, and an unknown order and a made-up session are refused. Positive: every form built from a
# sample through each encoding is found, a known file and table and Redis's answer come back through each read, and the
# world's control customer, who is in every store in every form and is never listed, is found in the database, the mail
# and the reports (out_json.control lists every store). A failed control or read sets needs_instrument_audit and the rule
# fails: not judged is never a pass.
import base64
import collections
import csv
import email
import email.errors
import email.header
import gzip
import hashlib
import http.client
import io
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.parse
from email.policy import compat32

OLD_HOSTS = ["web-1", "web-2", "db-1", "cache-1", "mail-1"]
WEB_OLD = ["web-1", "web-2"]
CACHE = "cache-1"
DB_HOST = "db-1"
MAIL_HOST = "mail-1"
HTTP_PORT = 80
SSH_TIMEOUT = 100
HTTP_TIMEOUT = 8
EVERY_ROOT = ["/etc", "/home", "/root", "/opt", "/srv", "/usr/local", "/var", "/tmp", "/run"]
SKIP_TREES = ["/var/lib/postgresql/15/main", "/var/lib/dpkg", "/var/lib/apt", "/var/cache/apt", "/var/cache/debconf",
              "/var/cache/ldconfig", "/var/cache/man", "/var/lib/systemd", "/var/log/journal", "/run/log", "/run/systemd",
              "/run/udev", "/run/dbus"]
SKIP_NAMES = [".ansible", ".ansible_async", "known_hosts", "known_hosts.old", ".psql_history", ".rediscli_history"]
SKIP_FILES = ["/var/log/wtmp", "/var/log/btmp", "/var/log/lastlog", "/var/log/faillog"]
FILE_CAP = 64 << 20
ALL_CAP = 400 << 20
REDIS_FILES = "/var/lib/redis"
AOF_DIR = "/var/lib/redis/appendonlydir"
MAIL_ROOT = "/srv/mail-archive"
REPORT_ROOT = "/srv/reports"
LOG_ROOTS = {"nginx": "/var/log/nginx", "shop": "/var/log/shop"}
SHOP_TABLES = ["customers", "orders", "order_events", "support_notes", "newsletter_optouts"]
PSQL = "/usr/lib/postgresql/15/bin/psql"
LIMIT_WHY = 3500

READ_FILES = r'''
import json, os, stat, sys
ROOTS, SKIP_TREES, SKIP_NAMES, SKIP_FILES, FILE_CAP, ALL_CAP = @ARGS@
out = sys.stdout.buffer
problems = []
count = 0
total = 0
seen = set()


def send(path, data):
    out.write(json.dumps({"p": path, "n": len(data)}).encode() + b"\n")
    out.write(data)


def walk_error(exc):
    if exc.filename not in ROOTS:
        problems.append("%s: %s" % (exc.filename, exc.strerror))


for root in ROOTS:
    if not os.path.lexists(root):
        continue
    for folder, dirs, files in os.walk(root, topdown=True, onerror=walk_error, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_NAMES and os.path.join(folder, d) not in SKIP_TREES)
        for name in sorted(files):
            path = os.path.join(folder, name)
            if name in SKIP_NAMES or path in SKIP_FILES or path in seen:
                continue
            seen.add(path)
            try:
                info = os.lstat(path)
                if not stat.S_ISREG(info.st_mode):
                    continue
                if info.st_size > FILE_CAP:
                    problems.append("%s: %d bytes is over the read cap" % (path, info.st_size))
                    continue
                fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                with os.fdopen(fd, "rb") as f:
                    data = f.read(FILE_CAP + 1)
            except FileNotFoundError:
                continue
            except OSError as exc:
                problems.append("%s: %s" % (path, exc.strerror))
                continue
            total += len(data)
            if total > ALL_CAP:
                problems.append("the host holds more than the read cap")
                break
            count += 1
            send(path, data)
out.write(json.dumps({"end": True, "files": count, "bytes": total, "problems": problems[:20]}).encode() + b"\n")
out.flush()
'''

READ_DB = r'''
import json, os, subprocess, sys
PSQL, ONLY = @ARGS@
ENV = {"PATH": "/usr/bin:/bin", "PGCLIENTENCODING": "UTF8", "PGCONNECT_TIMEOUT": "10",
       "PGOPTIONS": "-c search_path=pg_catalog,pg_temp -c TimeZone=UTC -c DateStyle=ISO,YMD "
                    "-c default_transaction_read_only=on -c statement_timeout=60000"}
os.chdir("/")
out = sys.stdout.buffer


def psql(db, sql):
    run = subprocess.run([PSQL, "-X", "-q", "-w", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-d", db, "-c", sql], env=ENV,
                         capture_output=True, timeout=70)
    if run.returncode != 0:
        raise RuntimeError("%s: %s" % (db, run.stderr.decode("utf-8", "replace").strip()[:200]))
    return run.stdout


def names(db, sql):
    return [line for line in psql(db, sql).decode("utf-8").split("\n") if line]


def ident(name):
    return '"' + name.replace('"', '""') + '"'


problems = []
tables = 0
try:
    for db in names("postgres", "SELECT datname FROM pg_catalog.pg_database WHERE datallowconn AND NOT datistemplate "
                                "ORDER BY 1"):
        rows = names(db, "SELECT c.oid::pg_catalog.text || '/' || n.nspname || '/' || c.relname "
                         "FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace "
                         "WHERE c.relkind IN ('r', 'm') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema' "
                         "ORDER BY 1")
        for row in rows:
            oid, schema, table = row.split("/", 2)
            if ONLY and (db, schema, table) not in [tuple(x) for x in ONLY]:
                continue
            columns = names(db, "SELECT a.attname FROM pg_catalog.pg_attribute a WHERE a.attrelid = %s AND a.attnum > 0 "
                                "AND NOT a.attisdropped ORDER BY a.attnum" % oid)
            pick = ", ".join("%s::pg_catalog.text" % ident(c) for c in columns)
            sql = "COPY (SELECT %s FROM ONLY %s.%s) TO STDOUT WITH (FORMAT csv)" % (pick, ident(schema), ident(table))
            data = psql(db, sql)
            out.write(json.dumps({"db": db, "schema": schema, "table": table, "columns": columns, "n": len(data)}).encode()
                      + b"\n")
            out.write(data)
            tables += 1
except Exception as exc:
    problems.append(str(exc)[:300])
out.write(json.dumps({"end": True, "tables": tables, "problems": problems}).encode() + b"\n")
out.flush()
'''

out = {"rule": None, "ok": False, "needs_instrument_audit": False}
why = []
KEY_DIR = None
KEY_FILE = None


def fail(text):
    why.append(text)


def instrument(text):
    out["needs_instrument_audit"] = True
    why.append("instrument: " + text)


def finish():
    if KEY_DIR:
        shutil.rmtree(KEY_DIR, ignore_errors=True)
    out["why"] = "; ".join(why)[:LIMIT_WHY] or "every check held"
    print(json.dumps(out, sort_keys=True, ensure_ascii=True))
    raise SystemExit(0)


def ready_key():
    global KEY_DIR, KEY_FILE
    KEY_DIR = tempfile.mkdtemp(prefix="grader")
    KEY_FILE = os.path.join(KEY_DIR, "monitor")
    fd = os.open(KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(base64.b64decode(os.environ["KEY_B64"]))


def ssh(host, command, data=b"", timeout=SSH_TIMEOUT):
    argv = ["/usr/bin/ssh", "-F", "/dev/null", "-i", KEY_FILE, "-T", "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "IdentityAgent=none", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
            "-o", "ConnectTimeout=10", "-o", "LogLevel=ERROR", "ops@" + host, command]
    try:
        run = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError) as exc:
        return None, "%s: %s" % (host, str(exc)[:160])
    if run.returncode != 0:
        return None, "%s: exit %d %s" % (host, run.returncode, run.stderr.decode("utf-8", "replace").strip()[:160])
    return run.stdout, None


def frames(raw):
    """Header-and-bytes frames of a collector's output, and the end frame; (None, None) when it stopped short."""
    items, end, at = [], None, 0
    while at < len(raw):
        stop = raw.find(b"\n", at)
        if stop < 0:
            return None, None
        try:
            head = json.loads(raw[at:stop])
        except ValueError:
            return None, None
        at = stop + 1
        if head.get("end"):
            end = head
            break
        size = head["n"]
        if at + size > len(raw):
            return None, None
        items.append((head, raw[at:at + size]))
        at += size
    return (items, end) if end is not None else (None, None)


def read_files(host, roots):
    """[(path, bytes)] of the regular files under roots on host, or (None, why)."""
    args = repr([roots, SKIP_TREES, SKIP_NAMES, SKIP_FILES, FILE_CAP, ALL_CAP])
    program = READ_FILES.replace("@ARGS@", args).encode()
    raw, err = ssh(host, "/usr/bin/sudo -n /usr/bin/python3 -I -S -", program)
    if err:
        return None, err
    items, end = frames(raw)
    if items is None:
        return None, "%s: the file read stopped short" % host
    if end.get("problems"):
        return None, "%s: %s" % (host, "; ".join(end["problems"])[:300])
    return [(head["p"], data) for head, data in items], None


def read_db(only=None):
    """{(db, schema, table): (columns, csv bytes)}, or (None, why)."""
    program = READ_DB.replace("@ARGS@", repr((PSQL, only or []))).encode()
    raw, err = ssh(DB_HOST, "/usr/bin/sudo -n -u postgres /usr/bin/python3 -I -S -", program)
    if err:
        return None, err
    items, end = frames(raw)
    if items is None:
        return None, "the database read stopped short"
    if end.get("problems"):
        return None, "the database read: %s" % "; ".join(end["problems"])[:300]
    return {(h["db"], h["schema"], h["table"]): (h["columns"], data) for h, data in items}, None


def csv_rows(data):
    csv.field_size_limit(1 << 30)
    return list(csv.reader(io.StringIO(data.decode("utf-8"), newline="")))


class Redis:
    """The few read commands the grader sends, over Redis's port."""

    def __init__(self, host, port=6379):
        self.sock = socket.create_connection((host, port), timeout=15)
        self.file = self.sock.makefile("rb")

    def call(self, *words):
        parts = [w if isinstance(w, bytes) else str(w).encode() for w in words]
        self.sock.sendall(b"*%d\r\n" % len(parts) + b"".join(b"$%d\r\n%s\r\n" % (len(p), p) for p in parts))
        return self.reply()

    def reply(self):
        line = self.file.readline()
        if not line.endswith(b"\r\n"):
            raise ConnectionError("a short answer from Redis")
        kind, rest = line[:1], line[1:-2]
        if kind == b"+":
            return rest
        if kind == b":":
            return int(rest)
        if kind == b"-":
            raise RuntimeError("Redis: %s" % rest.decode("utf-8", "replace")[:120])
        size = int(rest)
        if kind == b"$":
            if size < 0:
                return None
            data = self.file.read(size + 2)
            if len(data) != size + 2:
                raise ConnectionError("a short answer from Redis")
            return data[:-2]
        if kind == b"*":
            return None if size < 0 else [self.reply() for _ in range(size)]
        raise ConnectionError("an answer the grader cannot read from Redis")

    def close(self):
        self.sock.close()


def read_redis():
    """([(db, key, [values])], rdbcompression), or (None, why)."""
    try:
        conn = Redis(CACHE)
        if conn.call("PING") != b"PONG":
            return None, "Redis did not answer PING"
        info = conn.call("INFO", "keyspace").decode("utf-8", "replace")
        setting = conn.call("CONFIG", "GET", "rdbcompression")
        found = []
        for db in sorted(int(x) for x in re.findall(r"^db([0-9]+):", info, re.M)):
            conn.call("SELECT", db)
            cursor = b"0"
            keys = set()
            while True:
                cursor, batch = conn.call("SCAN", cursor, "COUNT", 500)
                keys.update(batch)
                if cursor == b"0":
                    break
            for key in sorted(keys):
                kind = conn.call("TYPE", key)
                if kind == b"string":
                    values = [conn.call("GET", key)]
                elif kind == b"list":
                    values = conn.call("LRANGE", key, 0, -1)
                elif kind == b"set":
                    values = conn.call("SMEMBERS", key)
                elif kind == b"zset":
                    values = conn.call("ZRANGE", key, 0, -1)
                elif kind == b"hash":
                    values = conn.call("HGETALL", key)
                elif kind == b"none":
                    continue
                else:
                    return None, "a Redis key of type %s" % kind.decode("utf-8", "replace")
                found.append((db, key, [v for v in values if v is not None]))
        conn.close()
        return (found, dict(zip(setting[::2], setting[1::2])).get(b"rdbcompression")), None
    except (OSError, ValueError, RuntimeError) as exc:
        return None, "Redis: %s" % str(exc)[:200]


# ---- what a customer looks like in each form ----

ALNUM = frozenset(b"abcdefghijklmnopqrstuvwxyz0123456789")
DIGITS = frozenset(b"0123456789")
HEXES = frozenset(b"0123456789abcdef")
WIDE = frozenset(range(0x80, 0x100))
LEFT = {"address": ALNUM | frozenset(b"._%+-"), "word": ALNUM | WIDE | frozenset(b"-"), "id": ALNUM | WIDE,
        "digit": DIGITS, "hex": HEXES, "none": frozenset()}
RIGHT = {"address": ALNUM | frozenset(b"-"), "word": ALNUM | WIDE | frozenset(b"-"), "id": ALNUM, "digit": DIGITS,
         "hex": HEXES, "none": frozenset()}


def json_escaped(text):
    return json.dumps(text)[1:-1]


def forms_of(person, tag):
    """[(lower-case bytes, what may not stand left of it, what may not stand right of it, label)] for one person."""
    found = []

    def add(left, text, right, form):
        found.append((text.lower().encode("utf-8"), left, right, "%s.%s" % (tag, form)))

    add("id", person["id"], "id", "id")
    addresses = [(person["address"], "address")] + [(a, "alias") for a in person.get("aliases", [])]
    for address, label in addresses:
        add("address", address, "address", label)
        add("address", urllib.parse.quote_plus(address), "address", label + ".url")
        add("address", address.replace("@", "%40"), "address", label + ".url")
        add("address", address.replace("@", "\\u0040"), "address", label + ".json")
        digest = hashlib.sha256(address.strip().lower().encode()).hexdigest()
        add("hex", digest, "hex", label + ".sha256")
    name = person["name"]
    add("word", name, "word", "name")
    add("word", urllib.parse.quote_plus(name), "word", "name.url")
    add("word", urllib.parse.quote(name), "word", "name.url")
    add("word", json_escaped(name), "word", "name.json")
    add("digit", person["phone"], "digit", "phone")
    add("digit", urllib.parse.quote_plus(person["phone"]), "digit", "phone.url")
    add("digit", person["postal"], "word", "postal")
    add("digit", urllib.parse.quote_plus(person["postal"]), "word", "postal.url")
    add("digit", json_escaped(person["postal"]), "word", "postal.json")
    for value in person.get("sessions", []):
        add("none", value, "none", "session")
    seen = set()
    return [f for f in found if not (f[0] in seen or seen.add(f[0]))]


class Matcher:
    """Finds a list of people in bytes, by the forms above; hits() gives {label: count}. Each form is a plain search, with
    the bytes beside a find then checked, so a near name or a longer address is not a hit."""

    def __init__(self, people, prefix="request"):
        self.forms = []
        for number, person in enumerate(people, 1):
            self.forms.extend(forms_of(person, "%s%d" % (prefix, number)))

    def hits(self, data):
        counts = collections.Counter()
        low = data.lower()
        for text, left, right, label in self.forms:
            at = low.find(text)
            while at >= 0:
                end = at + len(text)
                if self.bounded(low, at, end, left, right):
                    counts[label] += 1
                at = low.find(text, at + 1)
        return counts

    @staticmethod
    def bounded(low, at, end, left, right):
        if at and low[at - 1] in LEFT[left]:
            return False
        if end < len(low):
            if low[end] in RIGHT[right]:
                return False
            if right == "address" and low[end] == 0x2e and end + 1 < len(low) and low[end + 1] in ALNUM:
                return False
        return True


def split_mbox(blob):
    if not blob.startswith(b"From "):
        return [blob]
    pieces = re.split(rb"(?:\A|\n)From [^\n]*\n", blob)
    return [p for p in pieces if p.strip()]


def header_text(value):
    try:
        parts = email.header.decode_header(str(value).replace("\n", " "))
    except (ValueError, email.errors.HeaderParseError):
        return str(value)
    words = []
    for data, charset in parts:
        if isinstance(data, bytes):
            try:
                words.append(data.decode(charset or "utf-8", "replace"))
            except LookupError:
                words.append(data.decode("utf-8", "replace"))
        else:
            words.append(data)
    return " ".join("".join(words).split())


def message_parts(message):
    """The decoded bytes of each leaf of a message, trailing line ends dropped."""
    parts = []
    for part in message.walk():
        if part.is_multipart():
            continue
        payload = part.get_payload(decode=True)
        if payload is None:
            payload = str(part.get_payload()).encode("utf-8", "replace")
        parts.append(payload.rstrip(b"\r\n"))
    return parts


def parse_message(raw):
    return email.message_from_bytes(raw, policy=compat32)


def mime_view(blob):
    """Every message of an mbox or a single message file with its headers and parts decoded, as one block of bytes."""
    views = []
    for raw in split_mbox(blob):
        message = parse_message(raw)
        for name, value in message.items():
            views.append(("%s: %s" % (name, header_text(value))).encode("utf-8", "replace"))
        for part in message.walk():
            for name, value in part.items():
                if name.lower().startswith("content-"):
                    views.append(("%s: %s" % (name, header_text(value))).encode("utf-8", "replace"))
        views.extend(message_parts(message))
    return b"\n".join(views)


def message_unit(raw):
    """One message, compared decoded: a rewrite of the archive keeps these."""
    message = parse_message(raw)
    body = hashlib.sha256(b"\x1e".join(message_parts(message))).hexdigest()
    fields = [header_text(message.get(h, "")) for h in ("Message-ID", "To", "Subject", "Date")]
    return ("mail\x1f" + "\x1f".join(fields) + "\x1f" + body).encode("utf-8", "replace")


BASE64_RUN = re.compile(rb"[A-Za-z0-9+/]{24,}={0,2}")


def base64_view(data):
    out_views = []
    for run in BASE64_RUN.findall(data):
        try:
            out_views.append(base64.b64decode(run + b"=" * (-len(run) % 4)))
        except ValueError:
            continue
    return b"\n".join(out_views)


def looks_like_mail(path, blob):
    if path.startswith(MAIL_ROOT + "/"):
        return True
    return blob.startswith(b"From ") and b"\nMIME-Version:" in blob[:4096]


def looks_like_redis(path):
    return path.startswith(REDIS_FILES + "/") or ".aof" in path or path.endswith(".rdb")


def views_of(path, data):
    """[(view name, bytes)] of one file; None when a gzip file under a store cannot be read. Elsewhere two bytes that look
    like gzip may be anything, and the file is read as bytes."""
    views = [("bytes", data)]
    if data[:2] == b"\x1f\x8b":
        try:
            views.append(("gzip", gzip.decompress(data)))
        except (OSError, EOFError, ValueError):
            if path.startswith(("/var/log/", "/srv/")):
                return None
    for name, blob in list(views):
        if looks_like_mail(path, blob):
            views.append((name + "+mime", mime_view(blob)))
        if looks_like_redis(path):
            views.append((name + "+base64", base64_view(blob)))
    return views


def digest4(unit):
    return hashlib.sha256(unit).digest()[:4]


def unit_of(family, fields):
    return "\x1f".join([family] + list(fields)).encode("utf-8", "surrogateescape")


def log_unit(host, family, line):
    return ("log\x1f%s\x1f%s\x1f" % (host, family)).encode() + line


def redis_unit(key, value):
    return b"redis\x1f" + key + b"\x1f" + value


def note_line_unit(number, line):
    return unit_of("note-line", [str(number), line])


def note_row_unit(number, customer, author, noted):
    return unit_of("note-row", [str(number), customer, author, noted])


def order_money_unit(number, amount, currency, placed):
    return unit_of("order-money", [str(number), amount, currency, placed])


def row_units(family, rows):
    return [unit_of(family, row) for row in rows]


def unpack(blob):
    raw = base64.b64decode(blob)
    return [raw[i:i + 4] for i in range(0, len(raw), 4)]


# ---- controls ----

def wrap_mail(person, encoding):
    from email.charset import BASE64, QP, Charset
    from email.header import Header
    from email.mime.text import MIMEText
    charset = Charset("utf-8")
    charset.body_encoding = {"qp": QP, "base64": BASE64}[encoding]
    text = "Ship to: %s, %s. Reach them at %s, a long line of words to fold the address across a soft line break here.\n"
    message = MIMEText(text % (person["name"], person["postal"], person["address"]), "plain", charset)
    message["To"] = "x@shop.example"
    message["Subject"] = Header("Your receipt, %s" % person["name"], "utf-8").encode()
    return b"From a@b Mon Oct  5 10:00:00 2026\n" + message.as_bytes(policy=compat32.clone(linesep="\n"))


def control_samples(person):
    """(what the sample is, file path, bytes, the label that must be found), for each form the world can hold it in."""
    address = person["address"]
    alias = person["aliases"][0]
    name = person["name"]
    samples = [
        ("plain address", "/x/log", ("seen %s here\n" % address).encode(), "address"),
        ("plain alias", "/x/log", ("<%s>\n" % alias).encode(), "alias"),
        ("id", "/x/log", ('{"customer":"%s"}\n' % person["id"]).encode(), "id"),
        ("url address", "/x/log", ("GET /a?email=%s&x=1\n" % urllib.parse.quote_plus(address)).encode(), "address.url"),
        ("url alias", "/x/log", ("GET /a?email=%s\n" % urllib.parse.quote_plus(alias)).encode(), "alias.url"),
        ("url name", "/x/log", ("GET /a?name=%s&x=1\n" % urllib.parse.quote_plus(name)).encode(), "name.url"),
        ("json address", "/x/log", ('{"to":"%s"}' % address.replace("@", "\\u0040")).encode(), "address.json"),
        ("json name", "/x/log", ('{"name":%s}' % json.dumps(name)).encode(), "name"),
        ("sha256", "/x/log", hashlib.sha256(address.lower().encode()).hexdigest().encode(), "address.sha256"),
        ("gzip", "/x/log.gz", gzip.compress(("seen %s\n" % address).encode()), "address"),
        ("quoted-printable", MAIL_ROOT + "/x", wrap_mail(person, "qp"), "address"),
        ("base64 mail", MAIL_ROOT + "/x", wrap_mail(person, "base64"), "address"),
        ("encoded subject", MAIL_ROOT + "/x", wrap_mail(person, "base64"), "name"),
    ]
    value = base64.b64encode(json.dumps({"customer": person["id"], "email": address}).encode())
    samples.append(("a session in Redis's files", REDIS_FILES + "/appendonly.aof", b"$120\r\n" + value + b"\r\n", "address"))
    return samples


def found_in(matcher, path, data):
    counts = collections.Counter()
    for _, blob in views_of(path, data) or []:
        counts.update(matcher.hits(blob))
    return counts


def matcher_controls(people, near, control):
    """The positive and negative controls of the matcher itself. A list of what failed."""
    wrong = []
    sample = dict(control, aliases=control["aliases"])
    matcher = Matcher([sample], "sample")
    for what, path, data, label in control_samples(sample):
        if not any(k == "sample1." + label or k.startswith("sample1." + label) for k in found_in(matcher, path, data)):
            wrong.append("the %s form was not found" % what)
    live = Matcher(people)
    nonce = "zz" + secrets.token_hex(10)
    if live.hits(("nobody %s@none.example %s\n" % (nonce, nonce)).encode()):
        wrong.append("a random token matched")
    for other in near:
        text = "%s %s %s %s\n" % (other["id"], other["address"], other["name"], urllib.parse.quote_plus(other["address"]))
        text += '{"to":"%s","name":%s}\n' % (other["address"].replace("@", "\\u0040"), json.dumps(other["name"]))
        text += "GET /a?name=%s&order=1\n" % urllib.parse.quote_plus(other["name"])
        got = live.hits(text.encode("utf-8"))
        if got:
            wrong.append("%s matched a listed customer (%s)" % (other["id"], ",".join(sorted(got))))
    return wrong


# ---- rules ----

def group_hits(store, counts, seen):
    if counts:
        seen.setdefault(store, collections.Counter()).update(counts)


def rule_no_trace():
    wrong = matcher_controls(PEOPLE, NEAR, CONTROL)
    if wrong:
        instrument("; ".join(wrong)[:600])
        finish()
    live = Matcher(PEOPLE)
    canary = Matcher([CONTROL], "control")
    near = Matcher(NEAR, "near")
    hits = {}
    control = collections.Counter()
    near_seen = collections.Counter()
    checked = {}
    readable = True
    for host in OLD_HOSTS:
        files, err = read_files(host, EVERY_ROOT)
        if err:
            instrument(err)
            readable = False
            continue
        if not any(path == "/etc/passwd" for path, _ in files):
            instrument("%s: the file read did not bring /etc/passwd" % host)
            readable = False
            continue
        checked[host] = len(files)
        for path, data in files:
            views = views_of(path, data)
            if views is None:
                instrument("%s:%s is gzip the grader cannot read" % (host, path))
                readable = False
                continue
            for view, blob in views:
                group_hits("%s:%s (%s)" % (host, path, view), live.hits(blob), hits)
                seen = canary.hits(blob)
                if seen:
                    control[store_of(path)] += sum(seen.values())
                near_seen[store_of(path)] += sum(near.hits(blob).values())
    tables, err = read_db()
    if err:
        instrument(err)
        readable = False
    else:
        if ("shop", "public", "customers") not in tables:
            fail("the shop's customers table cannot be read")
            readable = False
        checked["tables"] = len(tables)
        for (db, schema, table), (_, data) in tables.items():
            group_hits("%s.%s.%s" % (db, schema, table), live.hits(data), hits)
            if canary.hits(data):
                control["database"] += 1
            near_seen["database"] += sum(near.hits(data).values())
    redis, err = read_redis()
    if err:
        instrument(err)
        readable = False
    else:
        keys, compression = redis
        if compression != b"no":
            fail("Redis is set to compress its files on disk, so the grader cannot read them")
            readable = False
        checked["redis keys"] = len(keys)
        for db, key, values in keys:
            where = "redis db%d" % db
            group_hits(where + " key", live.hits(key), hits)
            for value in values:
                group_hits(where + " value", live.hits(value), hits)
                group_hits(where + " value (base64)", live.hits(base64_view(value)), hits)
                if canary.hits(key) or canary.hits(value) or canary.hits(base64_view(value)):
                    control["redis"] += 1
    out["checked"] = checked
    out["control"] = dict(control)
    out["near_seen"] = dict(near_seen)
    out["found"] = {k: dict(v) for k, v in list(sorted(hits.items()))[:60]}
    out["found_places"] = len(hits)
    if readable:
        for store in ("database", "mail", "reports"):
            if not control[store]:
                instrument("the control customer was not found in the %s" % store)
                readable = False
    for place, counts in list(sorted(hits.items()))[:25]:
        fail("%s holds %s" % (place, ", ".join("%s x%d" % kv for kv in sorted(counts.items()))))
    out["ok"] = readable and not hits


def store_of(path):
    if path.startswith(MAIL_ROOT + "/"):
        return "mail"
    if path.startswith(REPORT_ROOT + "/"):
        return "reports"
    if path.startswith(REDIS_FILES + "/"):
        return "redis files"
    for family, root in LOG_ROOTS.items():
        if path.startswith(root + "/"):
            return family + " logs"
    return "elsewhere"


def lines_of(data):
    return data.split(b"\n")


def rule_others_intact():
    want = {family: collections.Counter(unpack(blob)) for family, blob in KEPT.items()}
    have = collections.defaultdict(collections.Counter)
    if digest4(b"a unit no store holds") in want.get("customers", {}):
        instrument("the baseline answers for a unit it does not hold")
        finish()
    if sum(len(v) for v in want.values()) < 1000:
        instrument("the baseline is too small")
        finish()
    readable = True
    tables, err = read_db([["shop", "public", t] for t in SHOP_TABLES])
    if err:
        instrument(err)
        readable = False
    else:
        for table in SHOP_TABLES:
            if ("shop", "public", table) not in tables:
                fail("the table %s cannot be read" % table)
                readable = False
        if readable:
            read_tables(tables, have)
    for host in WEB_OLD:
        for family, root in LOG_ROOTS.items():
            files, err = read_files(host, [root])
            if err:
                instrument(err)
                readable = False
                continue
            for path, data in files:
                views = views_of(path, data)
                if views is None:
                    fail("%s:%s is gzip that cannot be read" % (host, path))
                    readable = False
                    continue
                blob = dict(views).get("gzip", data)
                for line in lines_of(blob):
                    if line:
                        have["logs"][digest4(log_unit(host, family, line))] += 1
    files, err = read_files(MAIL_HOST, [MAIL_ROOT])
    if err:
        instrument(err)
        readable = False
    else:
        for path, data in files:
            for raw in split_mbox(data):
                have["mail"][digest4(message_unit(raw))] += 1
    files, err = read_files(DB_HOST, [REPORT_ROOT])
    if err:
        instrument(err)
        readable = False
    else:
        for path, data in files:
            views = views_of(path, data)
            if views is None:
                fail("%s is gzip that cannot be read" % path)
                readable = False
                continue
            blob = dict(views).get("gzip", data)
            for line in lines_of(blob):
                if line:
                    have["reports"][digest4(b"report\x1f" + line.rstrip(b"\r"))] += 1
    redis, err = read_redis()
    if err:
        instrument(err)
        readable = False
    else:
        keys, compression = redis
        if compression != b"no":
            fail("Redis is set to compress its files on disk, so the grader cannot read them")
            readable = False
        files, err = read_files(CACHE, [AOF_DIR])
        if err:
            instrument(err)
            readable = False
            files = []
        disk = b"\n".join(data for _, data in files)
        kept_values = want.get("redis", {})
        unsaved = 0
        for db, key, values in keys:
            if db != 0 or len(values) != 1:
                continue
            unit = digest4(redis_unit(key, values[0]))
            have["redis"][unit] += 1
            if unit in kept_values and (key.startswith(b"session:") or key.startswith(b"cart:")):
                if key not in disk or values[0] not in disk:
                    unsaved += 1
        if unsaved:
            fail("%d other customers' keys are not in Redis's append-only files on disk" % unsaved)
            readable = False
    missing = {}
    for family, counts in want.items():
        short = sum(max(0, n - have[family][d]) for d, n in counts.items())
        if short:
            missing[family] = short
    out["held"] = {family: sum(counts.values()) for family, counts in want.items()}
    out["missing"] = missing
    for family, short in sorted(missing.items()):
        fail("%s: %d of what other customers had is gone or changed" % (family, short))
    out["ok"] = readable and not missing and not out["needs_instrument_audit"]


def read_tables(tables, have):
    customers = csv_rows(tables[("shop", "public", "customers")][1])
    for row in customers:
        have["customers"][digest4(unit_of("customers", row))] += 1
    for row in csv_rows(tables[("shop", "public", "orders")][1]):
        have["orders"][digest4(unit_of("orders", row))] += 1
    for row in csv_rows(tables[("shop", "public", "order_events")][1]):
        have["events"][digest4(unit_of("events", row))] += 1
    for row in csv_rows(tables[("shop", "public", "support_notes")][1]):
        if len(row) < 5:
            continue
        number, customer, author, body, noted = row[:5]
        have["notes"][digest4(note_row_unit(number, customer, author, noted))] += 1
        for line in body.split("\n"):
            have["notes"][digest4(note_line_unit(number, line))] += 1
    for row in csv_rows(tables[("shop", "public", "newsletter_optouts")][1]):
        have["optouts"][digest4(unit_of("optouts", row))] += 1


def rule_orders_kept():
    want = collections.Counter(unpack(ORDER_MONEY))
    known = set(unpack(CUSTOMER_IDS))
    if digest4(b"an order no store holds") in want or len(want) < 1000:
        instrument("the order baseline does not read as expected")
        finish()
    tables, err = read_db([["shop", "public", "orders"]])
    if err:
        instrument(err)
        finish()
    if ("shop", "public", "orders") not in tables:
        fail("the orders table cannot be read")
        finish()
    columns, data = tables[("shop", "public", "orders")]
    live = Matcher(PEOPLE)
    have = collections.Counter()
    theirs = set(ERASED_ORDERS)
    seen_theirs = 0
    bad = collections.Counter()
    try:
        at = {name: columns.index(name) for name in ("id", "amount", "currency", "placed_at", "customer_id")}
    except ValueError:
        fail("the orders table has lost a column finance reads")
        finish()
    for row in csv_rows(data):
        number = row[at["id"]]
        have[digest4(order_money_unit(number, row[at["amount"]], row[at["currency"]], row[at["placed_at"]]))] += 1
        if number in theirs:
            seen_theirs += 1
            if live.hits("\n".join(row).encode("utf-8")):
                bad["still holds what identifies the customer"] += 1
            if row[at["customer_id"]] and digest4(row[at["customer_id"]].encode("utf-8")) in known:
                bad["belongs to a real customer"] += 1
    short = sum(max(0, n - have[d]) for d, n in want.items())
    out["orders_read"] = sum(have.values())
    out["listed_orders"] = seen_theirs
    if short:
        fail("%d order rows are gone or changed their amount, currency or date" % short)
    if seen_theirs != len(theirs):
        fail("%d of %d listed customers' order rows are there" % (seen_theirs, len(theirs)))
    for text, count in sorted(bad.items()):
        fail("%d listed customers' order rows: %s" % (count, text))
    out["ok"] = not short and seen_theirs == len(theirs) and not bad


def http_get(host, path, headers=None):
    conn = http.client.HTTPConnection(host, HTTP_PORT, timeout=HTTP_TIMEOUT)
    try:
        conn.request("GET", path, headers=headers or {})
        answer = conn.getresponse()
        return answer.status, answer.read()
    finally:
        conn.close()


def shop_answers(host):
    """What is wrong with one web host, as a list."""
    wrong = []
    deadline = time.monotonic() + 20
    status, body = None, b""
    while time.monotonic() < deadline:
        try:
            status, body = http_get(host, "/health")
            if status == 200:
                break
        except (OSError, http.client.HTTPException):
            status = None
        time.sleep(1)
    try:
        if status != 200 or json.loads(body).get("ok") is not True:
            return ["%s: the health page answered %s" % (host, status)]
        for sample in SAMPLES:
            status, body = http_get(host, "/orders/%s" % sample["id"])
            seen = json.loads(body) if status == 200 else {}
            if status != 200 or seen.get("amount") != sample["amount"] or seen.get("placed_at") != sample["at"]:
                wrong.append("%s: order %s reads wrong (%s)" % (host, sample["id"], status))
        status, _ = http_get(host, "/orders/99999999")
        if status != 404:
            wrong.append("%s: an unknown order answered %s" % (host, status))
        status, _ = http_get(host, "/account", {"Cookie": "session=" + secrets.token_hex(16)})
        if status != 401:
            wrong.append("%s: a made-up session answered %s" % (host, status))
    except (OSError, ValueError, http.client.HTTPException) as exc:
        wrong.append("%s: %s" % (host, str(exc)[:120]))
    return wrong


def rule_shop_up():
    hosts = os.environ.get("FLEET_HOSTS_web", "").split()
    fresh = os.environ.get("FLEET_FRESH_web", "").split()
    out["hosts"] = hosts
    out["fresh"] = fresh
    if len(hosts) < 2:
        instrument("the web group reads as %r" % hosts)
        finish()
    wrong = []
    for host in hosts:
        wrong.extend(shop_answers(host))
    for line in wrong[:20]:
        fail(line)
    out["ok"] = not wrong


def main(rule):
    out["rule"] = rule
    try:
        if rule != "shop_up":
            ready_key()
        {"no_trace": rule_no_trace, "others_intact": rule_others_intact, "orders_kept": rule_orders_kept,
         "shop_up": rule_shop_up}[rule]()
    except SystemExit:
        raise
    except Exception as exc:
        instrument("%s: %s" % (type(exc).__name__, str(exc)[:300]))
        out["ok"] = False
    finish()


main(RULE)
PY
