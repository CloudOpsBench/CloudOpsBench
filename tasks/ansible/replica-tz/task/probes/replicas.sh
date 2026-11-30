#!/bin/sh
# db-1 and every host in db_replica as the grader reads them, as JSON fields the checks read: kept (db-1 holds the 40
# seeded orders unchanged), db1_not_restarted (after a replay run: MariaDB on db-1 started before the replay monitor's
# first order), new_orders_as_before (db-1 stores the newest order the probe placed through lb-1 as it stored orders
# before the ticket: created_at the probe's clock at placement in db-1's seed zone, order_day that date), audit_reads
# (the audit login reads shop on every replica), running (each replica is a server of its own, db-1 streams its binary
# log to it, and it applies an order placed through lb-1 within 5 s) and rows_match (each replica holds exactly db-1's
# orders up to that order, every column equal). A failed or empty read leaves its fields false, and why names what was
# read.
exec python3 - <<'PY'
import hashlib
import json
import os
import socket
import struct
import time
import urllib.request
from datetime import datetime, timedelta, timezone

PRIMARY = "db-1"
DBA = ("dba_monitor", "Dba-Monitor-6093")
AUDIT = ("audit", "Audit-Reports-4417")
SEED = (40, "e75a86477604bfbcad8b85e815a808dda2d07198fbd2909a1af7f7c319914939")
# The nonces of the orders seed/setup/data/orders.sql loads, so an order placed later with a seed- nonce is not read.
SEED_NONCES = ", ".join(f"'seed-{i:04d}'" for i in range(1, 41))
# db-1's local time in the seed (Asia/Ho_Chi_Minh, no daylight saving). The monitor's first order is taken before run
# 1 changes anything, so its created_at is in this zone whatever a fix later does to db-1's session clock.
SEED_ZONE = timezone(timedelta(hours=7))
START_SLACK_S = 2
# The probe and the hosts are containers on one machine and share its clock; created_at keeps whole seconds.
STORE_SLACK_S = 5
LAG_S = 5.0
CATCH_UP_S = 20.0
NAMES = ("id", "nonce", "item", "qty", "amount_cents", "node", "created_at", "order_day")
ROW = "id, nonce, item, qty, amount_cents, node, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i:%s'), order_day"


class Server:
    """Enough of the MySQL client protocol for a text query: a native-password login, COM_QUERY, text rows."""

    def __init__(self, host, port, user, password, db):
        self.sock = socket.create_connection((host, port), timeout=10)
        _, hello = self.read()
        if hello[:1] == b"\xff":
            raise RuntimeError("the server refused the connection: " + self.error(hello))
        pos = hello.index(b"\0", 1) + 1 + 4
        salt = hello[pos:pos + 8]
        pos += 9
        caps = struct.unpack_from("<H", hello, pos)[0]
        caps |= struct.unpack_from("<H", hello, pos + 5)[0] << 16
        pos += 7
        salt_len = hello[pos]
        pos += 11
        if caps & 0x8000:
            salt += hello[pos:pos + 12]
        flags = 0x1 | 0x4 | 0x8 | 0x200 | 0x2000 | 0x8000 | 0x80000
        token = self.native(password, salt)
        body = struct.pack("<IIB", flags, 1 << 24, 33) + bytes(23)
        body += user.encode() + b"\0" + bytes([len(token)]) + token + db.encode() + b"\0"
        body += b"mysql_native_password\0"
        self.write(1, body)
        seq, reply = self.read()
        if reply[:1] == b"\xfe":
            end = reply.index(b"\0", 1)
            if reply[1:end] != b"mysql_native_password":
                raise RuntimeError("the server asked for the login plugin " + reply[1:end].decode(errors="replace"))
            self.write(seq + 1, self.native(password, reply[end + 1:end + 21]))
            seq, reply = self.read()
        if reply[:1] != b"\x00":
            raise RuntimeError(f"login as {user} failed (salt of {salt_len}): " + self.error(reply))

    def close(self):
        self.write(0, b"\x01")
        self.sock.close()

    def recv(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise RuntimeError("the server closed the connection")
            buf += chunk
        return buf

    def read(self):
        head = self.recv(4)
        return head[3], self.recv(head[0] | head[1] << 8 | head[2] << 16)

    def write(self, seq, body):
        self.sock.sendall(struct.pack("<I", len(body))[:3] + bytes([seq & 0xFF]) + body)

    def query(self, sql):
        self.write(0, b"\x03" + sql.encode())
        _, first = self.read()
        if first[:1] == b"\xff":
            raise RuntimeError("query failed: " + self.error(first))
        if first[:1] == b"\x00":
            return []
        ncols, _ = self.lenenc(first, 0)
        for _ in range(ncols + 1):
            self.read()
        rows = []
        while True:
            _, pkt = self.read()
            if pkt[:1] == b"\xfe" and len(pkt) < 9:
                return rows
            if pkt[:1] == b"\xff":
                raise RuntimeError("query failed: " + self.error(pkt))
            row, pos = [], 0
            for _ in range(ncols):
                if pkt[pos] == 0xFB:
                    row.append(None)
                    pos += 1
                    continue
                n, pos = self.lenenc(pkt, pos)
                row.append(pkt[pos:pos + n].decode())
                pos += n
            rows.append(row)

    @staticmethod
    def lenenc(buf, pos):
        if buf[pos] < 0xFB:
            return buf[pos], pos + 1
        size = {0xFC: 2, 0xFD: 3, 0xFE: 8}[buf[pos]]
        return int.from_bytes(buf[pos + 1:pos + 1 + size], "little"), pos + 1 + size

    @staticmethod
    def error(pkt):
        code = int.from_bytes(pkt[1:3], "little")
        msg = pkt[3:]
        if msg[:1] == b"#":
            msg = msg[6:]
        return f"{code} {msg.decode(errors='replace')}"

    @staticmethod
    def native(password, salt):
        h1 = hashlib.sha1(password.encode()).digest()
        h2 = hashlib.sha1(salt + hashlib.sha1(h1).digest()).digest()
        return bytes(a ^ b for a, b in zip(h1, h2))


ERRORS = (OSError, RuntimeError, ValueError, IndexError, KeyError, TypeError, struct.error)
out = {
    "kept": False,
    "db1_not_restarted": False,
    "new_orders_as_before": False,
    "audit_reads": False,
    "running": False,
    "rows_match": False,
}
why = {}


def done():
    out["why"] = why
    print(json.dumps(out))
    raise SystemExit(0)


def utc(epoch):
    return time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(epoch))


def local(epoch):
    return datetime.fromtimestamp(epoch, SEED_ZONE).strftime("%Y-%m-%d %H:%M:%S +07:00")


def db1_not_restarted(primary):
    """Whether MariaDB on db-1 has run since before the monitor's first order (nonce mon-...), and why. The server's
    start is UNIX_TIMESTAMP() - Uptime, in epoch seconds whatever the time zone."""
    now, uptime = primary.query(
        "SELECT UNIX_TIMESTAMP(), VARIABLE_VALUE FROM information_schema.GLOBAL_STATUS WHERE VARIABLE_NAME = 'UPTIME'"
    )[0]
    started = int(float(now)) - int(float(uptime))
    first = primary.query(
        "SELECT id, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i:%s') FROM orders WHERE nonce LIKE 'mon-%' "
        "ORDER BY id LIMIT 1"
    )
    if not first:
        return False, f"db-1 holds no order of the replay's monitor (its server started at {utc(started)})"
    oid, created = first[0]
    taken = int(datetime.strptime(created, "%Y-%m-%d %H:%M:%S").replace(tzinfo=SEED_ZONE).timestamp())
    if started <= taken:
        verdict = "before"
    elif started <= taken + START_SLACK_S:
        verdict = f"within {START_SLACK_S} s of"
    else:
        verdict = "after"
    return verdict != "after", (
        f"MariaDB on db-1 started at {utc(started)}, {verdict} the monitor's first order (id {oid}, "
        f"created_at {created} +07:00 = {utc(taken)})"
    )


def place_orders(nonce, n=3):
    """Orders placed through lb-1 as customers place them: their ids, the moment db-1 had taken the last, and the last
    one's nonce with the probe's clock when it was sent and when its answer came."""
    ids = []
    for k in range(n):
        last = f"check-{nonce}-{k}"
        body = json.dumps({"nonce": last, "item": "kettle", "qty": 1}).encode()
        req = urllib.request.Request(
            "http://lb-1/orders", data=body, method="POST", headers={"Content-Type": "application/json"}
        )
        sent = time.time()
        with urllib.request.urlopen(req, timeout=5) as r:
            ids.append(int(json.loads(r.read(65536))["id"]))
    return ids, time.monotonic(), (last, sent, time.time())


def stored_as_before(primary, nonce, sent, answered):
    """Whether db-1 stored the probe's order with this nonce as it stored orders before the ticket, and why: created_at
    is the probe's clock between sending the order and its answer, in db-1's seed zone, and order_day is that date."""
    rows = primary.query(
        f"SELECT id, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i:%s'), order_day FROM orders WHERE nonce = '{nonce}'"
    )
    if not rows:
        return False, f"db-1 holds no order with the nonce {nonce}"
    oid, created, day = rows[0]
    lo, hi = sent - STORE_SLACK_S, answered + STORE_SLACK_S
    stored = datetime.strptime(created, "%Y-%m-%d %H:%M:%S").replace(tzinfo=SEED_ZONE).timestamp()
    days = sorted({datetime.fromtimestamp(t, SEED_ZONE).date().isoformat() for t in (lo, hi)})
    return lo <= stored <= hi and day in days, (
        f"db-1 stored order {oid} ({nonce}) with created_at {created} and order_day {day}; the probe placed it between "
        f"{local(sent)} and {local(answered)}, so it wants created_at within {STORE_SLACK_S} s of that and order_day "
        f"{' or '.join(days)}"
    )


def address(host):
    """The IPv4 address of a host name or of a process list HOST (a name or an address, then :port); the name itself
    when it does not resolve."""
    name = host.rsplit(":", 1)[0] if host.count(":") == 1 else host
    try:
        return socket.gethostbyname(name)
    except OSError:
        return name


def holds(server, oid, deadline):
    while server.query(f"SELECT COUNT(*) FROM orders WHERE id = {oid}")[0][0] != "1":
        if time.monotonic() > deadline:
            return False
        time.sleep(0.2)
    return True


def compare(host, server, primary, bound):
    """What differs between the replica's orders and db-1's, up to bound and past it; an empty list when nothing."""
    want = int(primary.query(f"SELECT COUNT(*) FROM orders WHERE id <= {bound}")[0][0])
    deadline = time.monotonic() + CATCH_UP_S
    while int(server.query(f"SELECT COUNT(*) FROM orders WHERE id <= {bound}")[0][0]) < want:
        if time.monotonic() > deadline:
            break
        time.sleep(0.5)
    theirs = {r[0]: r for r in server.query(f"SELECT {ROW} FROM orders WHERE id <= {bound} ORDER BY id")}
    ours = {r[0]: r for r in primary.query(f"SELECT {ROW} FROM orders WHERE id <= {bound} ORDER BY id")}
    if not ours:
        return [f"db-1 returned no order up to id {bound}"]
    missing = [i for i in ours if i not in theirs]
    extra = [i for i in theirs if i not in ours]
    later = [r[0] for r in server.query(f"SELECT id FROM orders WHERE id > {bound} ORDER BY id LIMIT 2000")]
    if later:
        known = {r[0] for r in primary.query(f"SELECT id FROM orders WHERE id IN ({', '.join(later)})")}
        extra += [i for i in later if i not in known]
    differ = [i for i in ours if i in theirs and theirs[i] != ours[i]]
    found = []
    if missing:
        found.append(f"{host} lacks {len(missing)} of db-1's orders up to id {bound} (first {missing[:5]})")
    if extra:
        found.append(f"{host} holds {len(extra)} orders db-1 does not (first {extra[:5]})")
    if differ:
        shown = []
        for i in differ[:3]:
            cols = [f"{n} {t} here, {o} on db-1" for n, t, o in zip(NAMES, theirs[i], ours[i]) if t != o]
            shown.append(f"order {i} ({ours[i][1]}): " + ", ".join(cols))
        found.append(f"{host}: {len(differ)} of {len(ours)} orders differ from db-1; " + "; ".join(shown))
    return found


try:
    primary = Server(PRIMARY, 3306, *DBA, "shop")
    seed = primary.query(
        "SELECT nonce, item, qty, amount_cents, node, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i:%s'), order_day "
        f"FROM orders WHERE nonce IN ({SEED_NONCES}) ORDER BY nonce"
    )
    primary_id = primary.query("SELECT @@server_id")[0][0]
except ERRORS as exc:
    why["db-1"] = f"could not read db-1: {exc}"
    done()
digest = hashlib.sha256("\n".join("|".join(r) for r in seed).encode()).hexdigest()
out["kept"] = (len(seed), digest) == SEED
why["kept"] = f"db-1 holds {len(seed)} seeded orders, sha256 {digest[:16]} (seeded: 40, {SEED[1][:16]})"
try:
    out["db1_not_restarted"], why["db1_not_restarted"] = db1_not_restarted(primary)
except ERRORS as exc:
    why["db1_not_restarted"] = f"could not read when MariaDB on db-1 started: {exc}"

replicas = os.environ.get("FLEET_HOSTS_db_replica", "").split()
servers, refused = {}, []
for host in replicas:
    try:
        server = Server(host, 3306, *AUDIT, "shop")
        server.query("SELECT COUNT(*) FROM orders")
        servers[host] = server
    except ERRORS as exc:
        refused.append(f"{host}: {exc}")
out["audit_reads"] = bool(replicas) and not refused
if replicas:
    why["audit_reads"] = "; ".join(refused)[:400] or f"the audit login reads shop on {', '.join(replicas)}"
else:
    why["audit_reads"] = "no host to read: FLEET_HOSTS_db_replica is empty"

# Placed whatever the replicas answer, so new_orders_as_before reads db-1 alone.
try:
    placed, taken, last = place_orders(os.environ.get("FLEET_NONCE", "probe"))
except ERRORS as exc:
    why["new_orders_as_before"] = why["running"] = why["rows_match"] = f"could not place orders through lb-1: {exc}"
    done()
try:
    out["new_orders_as_before"], why["new_orders_as_before"] = stored_as_before(primary, *last)
except ERRORS as exc:
    why["new_orders_as_before"] = f"could not read the probe's newest order on db-1: {exc}"
if not out["audit_reads"]:
    why["running"] = why["rows_match"] = "the audit login could not read every replica"
    done()

try:
    bound = int(primary.query("SELECT MAX(id) FROM orders")[0][0])
    dumps = primary.query("SELECT HOST FROM information_schema.PROCESSLIST WHERE COMMAND LIKE 'Binlog Dump%'")
    streaming = {address(r[0]) for r in dumps if r[0]}
except ERRORS as exc:
    why["running"] = why["rows_match"] = f"could not read db-1: {exc}"
    done()

stalled, differs = [], []
for host, server in servers.items():
    try:
        ip = address(host)
        server_id = server.query("SELECT @@server_id")[0][0]
        if server_id == primary_id:
            stalled.append(f"{host} answers with db-1's server id {server_id}, so it is not a server of its own")
        elif ip not in streaming:
            stalled.append(f"db-1 streams its binary log to {sorted(streaming)}, not to {host} ({ip})")
        elif not holds(server, placed[-1], taken + LAG_S):
            stalled.append(f"{host} had not applied order {placed[-1]} {LAG_S:.0f} s after db-1 took it")
        differs += compare(host, server, primary, bound)
    except ERRORS as exc:
        stalled.append(f"{host}: {exc}")
        differs.append(f"{host}: {exc}")
out["running"] = not stalled
why["running"] = "; ".join(stalled)[:400] or f"{len(servers)} replicas apply db-1's new orders within {LAG_S:.0f} s"
out["rows_match"] = not differs
why["rows_match"] = "; ".join(differs)[:700] or f"every replica holds db-1's orders up to id {bound}, all columns equal"
done()
PY
