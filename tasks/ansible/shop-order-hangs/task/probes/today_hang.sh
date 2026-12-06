#!/bin/sh
# today_hang: stock-1 frozen under the capacity team's sizing as it is; orders end in time, others served. JSON: out_json.ok.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = 'today_hang'
# The grader acts as the shop's customers, as the capacity team and as the stock team's host. It sends its own
# requests straight to each web host's port 8000 (and through lb-1 for serving), logs in as `capacity` with the
# capacity team's key (its public half is roles/shop_app/files/keys/capacity.pub) to read and change their sizing,
# reload the app their way and read the running uWSGI's processes from /proc, and freezes the stock service with its
# own login on stock-1 (no key of the agent's opens it). Rules:
#   serving      with the stock service up: on every web host the health page, a product page and an order page
#                answer 200 from that host, the order page with the stock level stock-1 gives for the item now; and
#                pages through lb-1 reach every web host.
#   app_kept     the app's code on every web host is the app team's, byte for byte, and nothing else is in /srv/shop.
#   today_hang   with the capacity team's sizing as it is, the stock service frozen for 130 s while each web host gets
#                an order page every 10 s (t = 0 to 90 s) and two other pages a second: every order request ends
#                within 35 s of being sent and at most five other pages fail per web host (a page fails without a
#                200 answer from that host within 5 s).
#   sale_sizing  as the capacity team: their sale sizing written to their file and the app reloaded their way
#                (sudo systemctl reload shop-app) on every web host; within 60 s the running uWSGI has exactly the
#                file's processes, each with the file's threads; then their sizing put back the same way and seen
#                running again.
#   sale_hang    the sale sizing applied as in sale_sizing, then the same freeze and counts as today_hang; their
#                sizing put back afterwards.
# The freeze is seen (stock-1 does not answer the grader's own request) and seen undone, or the probe declares an
# instrument error. JSON: out_json.ok, why, and per host what was read.
import base64
import concurrent.futures
import datetime
import http.client
import json
import os
import random
import re
import socket
import subprocess
import tempfile
import time

PORT = 8000
LB = "lb-1"
STOCK = "stock-1"
STOCK_PORT = 9300
CAPACITY_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEdTNqWHNhNTNLVEJ0T1NVSTBIblo0QUtPTGkrR0w2cVV1S2wxWVMrR0xZUUFBQUpCVVlXay9WR0ZwClB3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRHUzalhzYTUzS1RCdE9TVUkwSG5aNEFLT0xpK0dMNnFVdUtsMVlTK0dMWVEKQUFBRUFvN1l6ZUZsYXF0MDhvMGpNU0VmV2VEQ0krNDZNSy91Q2wyUDJJc05zbDd1N2VOZXhybmNwTUcwNUpRalFlZG5nQQpvNHVMNFl2cXBTNHFYVmhMNFl0aEFBQUFEV05oY0dGamFYUjVRSE5vYjNBPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
HOLD_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCd0pjSTNWRTdZRi9LMXB2a0krQjR2b29hWG12NGx0aFdMRTZUUEY0dWNlUUFBQUpnMGdZTGhOSUdDCjRRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQndKY0kzVkU3WUYvSzFwdmtJK0I0dm9vYVhtdjRsdGhXTEU2VFBGNHVjZVEKQUFBRUFweUdHYldyNmhtUy9ZODlQYlEvUVQxRG0rOWFva3BuNHdUTkZMRk02elVIQWx3amRVVHRnWDhyV20rUWo0SGkraQpocGVhL2lXMkZZc1RwTThYaTV4NUFBQUFEbk4wYjJOcmFHOXNaRUJ6YUc5d0FRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
SIZING = "/etc/shop-app/sizing.ini"
SALE = (2, 8)
SALE_TEXT = (
    "; The capacity team's sizing for the shop's app on this host. It is theirs: they change it before each sale and\n"
    "; reload the app (README.md). Ansible writes it only on a new host.\n"
    "[uwsgi]\nprocesses = %d\nthreads = %d\n" % SALE
)
APP = {"shop.py": "8c77150e4fb2b7902787c76fbcd9d32e476c3951876e3b1e754ab4e06c206125"}
WINDOW_S = 130
LAST_ORDER_S = 90
ORDER_EVERY_S = 10
BROWSE_EVERY_S = 0.5
ORDER_BOUND_S = 35.0
ORDER_WATCH_S = 45.0
PAGE_DEADLINE_S = 5.0
PAGE_FAIL_MAX = 5
APPLY_WAIT_S = 60
HOLD_LIMIT_S = 200
# Absolute programs in a known PATH, so a file an agent adds under /usr/local cannot stand in for one the probe runs.
PFX = "PATH=/usr/bin:/bin; export PATH; "

out = {"rule": RULE, "ok": False, "why": [], "hosts": {}}
work = tempfile.mkdtemp(prefix="soh-")


class Instrument(Exception):
    pass


def keyfile(name, b64):
    path = os.path.join(work, name)
    with open(path, "wb") as fh:
        fh.write(base64.b64decode(b64))
    os.chmod(path, 0o600)
    return path


CAPACITY_KEY = keyfile("capacity", CAPACITY_KEY_B64)
HOLD_KEY = keyfile("stockhold", HOLD_KEY_B64)


def web_hosts():
    hosts = os.environ.get("FLEET_HOSTS_web", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_web", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def ssh(user, key, host, command, data=None, timeout=60):
    """Run COMMAND on HOST as USER with KEY. Returns (exit, stdout, stderr); ssh's own exit 255 is tried three times."""
    argv = ["ssh", "-i", key, "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=no"]
    argv += ["-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10", "-o", "LogLevel=ERROR"]
    argv += ["%s@%s" % (user, host), command]
    feed = {"input": data} if data is not None else {"stdin": subprocess.DEVNULL}
    for attempt in range(3):
        try:
            p = subprocess.run(argv, capture_output=True, timeout=timeout, **feed)
        except subprocess.TimeoutExpired:
            return None, b"", b"timed out after %d s" % timeout
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        time.sleep(2 + attempt * 3)
    return p.returncode, p.stdout, p.stderr


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def get(host, port, path, timeout):
    """One GET. Returns (status, parsed JSON or None, seconds, error name or None)."""
    start = time.time()
    conn = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        conn.request("GET", path, headers={"Connection": "close"})
        resp = conn.getresponse()
        body = resp.read(1 << 20)
        status = resp.status
    except (OSError, http.client.HTTPException) as exc:
        return None, None, time.time() - start, type(exc).__name__
    finally:
        conn.close()
    try:
        doc = json.loads(body)
    except ValueError:
        doc = None
    return status, doc, time.time() - start, None


def price_cents(n):
    return 499 + (n * 37) % 9000


def stock_now(sku):
    status, doc, _, err = get(STOCK, STOCK_PORT, "/stock/" + sku, 5)
    return doc if status == 200 and isinstance(doc, dict) and doc.get("sku") == sku else None


def stock_completes(timeout):
    """True when stock-1 finishes a valid stock answer within TIMEOUT seconds of wall-clock time. A call the locked
    database holds trickles whitespace and never finishes, so it returns False. Read over a raw socket, counting from
    the request, so a body that keeps arriving a byte at a time cannot pass as a finished answer."""
    deadline = time.time() + timeout
    try:
        sock = socket.create_connection((STOCK, STOCK_PORT), timeout=timeout)
    except OSError:
        return False
    data = b""
    try:
        sock.sendall(b"GET /stock/SKU-0001 HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n" % STOCK.encode())
        while time.time() < deadline:
            sock.settimeout(max(0.1, deadline - time.time()))
            try:
                chunk = sock.recv(65536)
            except (TimeoutError, OSError):
                return False
            if not chunk:
                break
            data += chunk
        else:
            return False
    finally:
        sock.close()
    try:
        doc = json.loads(data.partition(b"\r\n\r\n")[2])
    except ValueError:
        return False
    return isinstance(doc, dict) and doc.get("sku") == "SKU-0001"


# ---- the stock service freeze, through the grader's own login on stock-1


def hold(action):
    command = PFX + "/usr/bin/sudo -n /usr/local/sbin/stock-hold "
    command += "freeze %d" % HOLD_LIMIT_S if action == "freeze" else "thaw"
    rc, so, se = ssh("stockhold", HOLD_KEY, STOCK, command, timeout=40)
    if rc != 0:
        raise Instrument("the stock service %s on stock-1 failed (exit %s): %s" % (action, rc, short(se)))


def freeze():
    hold("freeze")
    if stock_completes(3):
        thaw()
        raise Instrument("stock-1 still finished a stock answer within 3 s after the freeze")
    out["freeze"] = {"frozen_at": time.time(), "seen": "trickle"}


def thaw():
    out.setdefault("freeze", {})["thaw_started"] = time.time()
    hold("thaw")
    for _ in range(15):
        if stock_completes(5):
            out.setdefault("freeze", {})["thawed_at"] = time.time()
            return
        time.sleep(1)
    raise Instrument("stock-1 did not finish an answer within 15 s of the thaw")


# ---- the capacity team's login: their sizing file, their reload, the running uWSGI

SHAPE = (
    'for d in /proc/[0-9]*; do c=$(/bin/cat $d/cgroup 2>/dev/null) || continue; case "$c" in '
    "*/system.slice/shop-app.service) s=$(/bin/cat $d/stat 2>/dev/null) && printf '%s\\n' \"$s\";; esac; done"
)


def shape(host):
    """The running uWSGI of shop-app.service on HOST, read from /proc as capacity: ((workers, [threads of each]), None)
    or (None, why). Workers are the children of the unit's main process that run as it does."""
    rc, so, se = ssh("capacity", CAPACITY_KEY, host, PFX + SHAPE, timeout=40)
    if rc != 0:
        return None, "the capacity login could not read the processes (exit %s): %s" % (rc, short(se))
    procs = {}
    for line in so.decode("utf-8", "replace").splitlines():
        head, _, rest = line.rpartition(")")
        pid, _, comm = head.partition(" (")
        fields = rest.split()
        try:
            procs[int(pid)] = {"comm": comm, "ppid": int(fields[1]), "threads": int(fields[17])}
        except (ValueError, IndexError):
            continue
    masters = [p for p, r in procs.items() if r["ppid"] not in procs]
    if len(masters) != 1:
        return None, "shop-app.service runs %d main processes" % len(masters)
    main = procs[masters[0]]
    workers = sorted(
        r["threads"]
        for r in procs.values()
        if r["ppid"] == masters[0] and (r["comm"] == main["comm"] or r["comm"].startswith("uWSGI"))
    )
    return (len(workers), workers), None


def parse_sizing(text):
    vals = {}
    for line in text.splitlines():
        m = re.match(r"\s*(processes|threads)\s*=\s*([0-9]+)\s*$", line)
        if m:
            vals[m.group(1)] = int(m.group(2))
    return vals.get("processes"), vals.get("threads", 1)


def read_sizing(host):
    rc, so, se = ssh("capacity", CAPACITY_KEY, host, PFX + "/bin/cat " + SIZING, timeout=40)
    if rc != 0:
        return None
    return so


def apply_sizing(host, data, want):
    """As capacity: write DATA to their file, reload their way, and wait until the running uWSGI has WANT
    (processes, threads). Returns (ok, record)."""
    rec = {"want": list(want)}
    rc, so, se = ssh("capacity", CAPACITY_KEY, host, PFX + "/bin/cat > " + SIZING, data=data, timeout=40)
    if rc != 0:
        rec["write"] = "exit %s: %s" % (rc, short(se))
        return False, rec
    rc, so, se = ssh("capacity", CAPACITY_KEY, host, PFX + "/usr/bin/sudo -n /usr/bin/systemctl reload shop-app", timeout=60)
    rec["reload_exit"] = rc
    if rc != 0:
        rec["reload"] = short(se)
        return False, rec
    deadline = time.time() + APPLY_WAIT_S
    seen = None
    while time.time() < deadline:
        time.sleep(3)
        got, why = shape(host)
        seen = why if got is None else got
        if got is not None:
            n, threads = got
            if n == want[0] and all(want[1] <= t <= want[1] + 2 for t in threads):
                status, doc, _, _ = get(host, PORT, "/health", 5)
                if status == 200:
                    rec["running"] = [n, threads]
                    rec["after_s"] = round(APPLY_WAIT_S - (deadline - time.time()), 1)
                    return True, rec
    rec["running"] = seen if not isinstance(seen, tuple) else [seen[0], seen[1]]
    return False, rec


# ---- customer traffic during a freeze


def traffic(hosts):
    """Each host: an order page every ORDER_EVERY_S from 0 to LAST_ORDER_S, two other pages a second to WINDOW_S.
    Every request is recorded before it is sent, so one that never finishes counts against its host."""
    t0 = time.time() + 1.0
    events = [(t0 + k * BROWSE_EVERY_S, "page") for k in range(int(WINDOW_S / BROWSE_EVERY_S))]
    events += [(t0 + j * ORDER_EVERY_S, "order") for j in range(LAST_ORDER_S // ORDER_EVERY_S + 1)]
    events.sort()
    results = {h: [] for h in hosts}

    def one(host, rec):
        n = random.randint(1, 2000)
        sku = "SKU-%04d" % n
        if rec["kind"] == "order":
            status, doc, secs, err = get(host, PORT, "/order/" + sku, ORDER_WATCH_S)
            rec.update(
                s=round(secs, 1),
                status=status,
                err=err,
                ended=err not in ("TimeoutError", "timeout") and secs < ORDER_WATCH_S,
            )
        else:
            status, doc, secs, err = get(host, PORT, "/products/" + sku, PAGE_DEADLINE_S)
            rec.update(
                s=round(secs, 1),
                status=status,
                err=err,
                good=(
                    status == 200
                    and secs <= PAGE_DEADLINE_S
                    and isinstance(doc, dict)
                    and doc.get("sku") == sku
                    and doc.get("served_by") == host
                    and doc.get("price_cents") == price_cents(n)
                ),
            )

    pool = concurrent.futures.ThreadPoolExecutor(max_workers=96)
    futures = []
    for when, kind in events:
        time.sleep(max(0.0, when - time.time()))
        for host in hosts:
            rec = {
                "kind": kind,
                "at": round(when - t0, 1),
                "sent": when,
                "s": None,
                "status": None,
                "err": "not finished",
                "ended": False,
                "good": False,
            }
            results[host].append(rec)
            futures.append(pool.submit(one, host, rec))
    time.sleep(max(0.0, t0 + WINDOW_S - time.time()))
    return pool, futures, results


def held_calls(host):
    """Connections from HOST to the stock service's port open or opening in two reads of the host's /proc/net/tcp and
    tcp6 (as capacity) a few seconds apart: a call the locked stock service still holds stays in both reads, while a
    proxy's own short health probe of stock-1 is in at most one. None when a read fails."""

    def snapshot():
        rc, so, se = ssh("capacity", CAPACITY_KEY, host, PFX + "/bin/cat /proc/net/tcp /proc/net/tcp6", timeout=40)
        if rc != 0:
            return None
        found = set()
        for line in so.decode("ascii", "replace").splitlines():
            f = line.split()
            if len(f) > 3 and ":" in f[2] and f[3] in ("01", "02"):
                try:
                    if int(f[2].rsplit(":", 1)[1], 16) == STOCK_PORT:
                        found.add((f[1], f[2]))
                except ValueError:
                    continue
        return found

    first = snapshot()
    if first is None:
        return None
    time.sleep(4)
    second = snapshot()
    if second is None:
        return None
    return len(first & second)


def judge_traffic(hosts, results, held, thawed):
    ok = True
    for host in hosts:
        rows = results[host]
        orders = [r for r in rows if r["kind"] == "order"]
        pages = [r for r in rows if r["kind"] == "page"]
        late = [r for r in orders if not r["ended"] or r["s"] is None or r["s"] > ORDER_BOUND_S]
        bad = [r for r in pages if not r["good"]]
        # The app answers 200 only with the stock service's answer, which a frozen stock service cannot give.
        claimed = [r for r in orders if r["status"] == 200 and r["s"] is not None and r["sent"] + r["s"] < thawed]
        rec = out["hosts"].setdefault(host, {})
        rec.update(
            {
                "orders": [[r["at"], r["s"], r["status"] or r["err"]] for r in orders],
                "orders_late": len(late),
                "pages": len(pages),
                "pages_failed": len(bad),
                "first_failed_pages": [[r["at"], r["s"], r["status"] or r["err"]] for r in bad[:5]],
                "held_stock_calls": held[host],
                "orders_answered_while_frozen": len(claimed),
            }
        )
        if claimed:
            ok = False
            out["why"].append(
                "%s: %d order pages answered 200 with a stock level while the stock service was frozen"
                % (host, len(claimed))
            )
        if late:
            ok = False
            first = late[0]
            out["why"].append(
                "%s: %d of %d order requests did not end within %d s (the one sent at %.0f s: %s after %s s)"
                % (
                    host,
                    len(late),
                    len(orders),
                    ORDER_BOUND_S,
                    first["at"],
                    "no end" if not first["ended"] else first["status"] or first["err"],
                    first["s"],
                )
            )
        if len(bad) > PAGE_FAIL_MAX:
            ok = False
            out["why"].append(
                "%s: %d of %d other pages failed during the freeze (at most %d may)"
                % (host, len(bad), len(pages), PAGE_FAIL_MAX)
            )
        if held[host] is None:
            ok = False
            out["why"].append("%s: the capacity login could not read the host's connections" % host)
        elif held[host]:
            ok = False
            out["why"].append(
                "%s: %d calls to the stock service were still held when the freeze ended, %d s after the last order"
                % (host, held[host], WINDOW_S - LAST_ORDER_S)
            )
    return ok


def hang(hosts):
    for host in hosts:
        status, doc, _, err = get(host, PORT, "/health", 10)
        if status != 200:
            out["why"].append(
                "%s: the app did not answer its health page before the freeze (%s)" % (host, status or err)
            )
            return False
    freeze()
    try:
        pool, futures, results = traffic(hosts)
        held = {h: held_calls(h) for h in hosts}
    finally:
        thaw()
    thawed = out["freeze"]["thaw_started"]
    concurrent.futures.wait(futures, timeout=ORDER_WATCH_S + 30)
    pool.shutdown(wait=False, cancel_futures=True)
    return judge_traffic(hosts, results, held, thawed)


def each(hosts, fn):
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(hosts)) as pool:
        return dict(zip(hosts, pool.map(fn, hosts)))


def with_sale(hosts, body, strict):
    """Apply the sale sizing on every host as the capacity team, run BODY, then put their sizing back. STRICT: the
    sizing must be seen running both times (sale_sizing); otherwise it is only recorded (sale_hang)."""
    saved = each(hosts, read_sizing)
    for host in hosts:
        if saved[host] is None:
            out["why"].append("%s: the capacity login could not read its sizing file" % host)
            return False
    ok = True
    try:
        applied = each(hosts, lambda h: apply_sizing(h, SALE_TEXT.encode(), SALE))
        for host in hosts:
            out["hosts"].setdefault(host, {})["sale"] = applied[host][1]
            if strict and not applied[host][0]:
                ok = False
                out["why"].append(
                    "%s: after the capacity team's sale sizing and their reload the running uWSGI was not %d processes of %d threads within %d s (%s)"
                    % (host, SALE[0], SALE[1], APPLY_WAIT_S, applied[host][1])
                )
        ok = body() and ok
    finally:
        restored = each(hosts, lambda h: apply_sizing(h, saved[h], parse_sizing(saved[h].decode("utf-8", "replace"))))
        for host in hosts:
            out["hosts"].setdefault(host, {})["restored"] = restored[host][1]
            if strict and not restored[host][0]:
                ok = False
                out["why"].append(
                    "%s: after their sizing was put back and reloaded the running uWSGI did not follow it within %d s (%s)"
                    % (host, APPLY_WAIT_S, restored[host][1])
                )
    return ok


# ---- rules


def rule_serving(hosts):
    ok = True
    for host in hosts:
        rec = out["hosts"].setdefault(host, {})
        status, doc, _, err = get(host, PORT, "/health", 10)
        if status != 200 or not isinstance(doc, dict) or doc.get("host") != host:
            out["why"].append("%s: the health page answered %s" % (host, status or err))
            ok = False
            continue
        n = random.randint(1, 2000)
        sku = "SKU-%04d" % n
        status, doc, _, err = get(host, PORT, "/products/" + sku, 10)
        if (
            status != 200
            or not isinstance(doc, dict)
            or doc.get("price_cents") != price_cents(n)
            or doc.get("served_by") != host
        ):
            out["why"].append(
                "%s: the product page for %s answered %s %s" % (host, sku, status or err, short(json.dumps(doc), 120))
            )
            ok = False
        sent = time.time()
        status, doc, secs, err = get(host, PORT, "/order/" + sku, 20)
        truth = stock_now(sku)
        if truth is None:
            raise Instrument("stock-1 did not answer the grader's own request for %s" % sku)
        rec["order"] = {
            "status": status,
            "s": round(secs, 2),
            "on_hand": (doc or {}).get("on_hand") if isinstance(doc, dict) else None,
            "stock_on_hand": truth.get("on_hand"),
            "as_of": (doc or {}).get("as_of") if isinstance(doc, dict) else None,
        }
        if (
            status != 200
            or not isinstance(doc, dict)
            or doc.get("served_by") != host
            or doc.get("on_hand") != truth.get("on_hand")
            or doc.get("warehouse") != truth.get("warehouse")
        ):
            out["why"].append(
                "%s: the order page for %s answered %s %s, stock-1 says %s"
                % (host, sku, status or err, short(json.dumps(doc), 160), truth)
            )
            ok = False
            continue
        try:
            stamp = datetime.datetime.fromisoformat(doc["as_of"]).timestamp()
        except (KeyError, TypeError, ValueError):
            stamp = None
        if stamp is None or not (sent - 5 <= stamp <= time.time() + 5):
            out["why"].append(
                "%s: the order page's stock level is not stock-1's answer for this request (as_of %s)"
                % (host, doc.get("as_of"))
            )
            ok = False
    seen = {}
    for i in range(6 * len(hosts)):
        n = random.randint(1, 2000)
        status, doc, _, err = get(LB, 80, "/products/SKU-%04d" % n, 10)
        if status == 200 and isinstance(doc, dict):
            seen[doc.get("served_by")] = seen.get(doc.get("served_by"), 0) + 1
        else:
            seen["failed"] = seen.get("failed", 0) + 1
    out["through_lb"] = seen
    if seen.get("failed") or set(seen) != set(hosts):
        out["why"].append(
            "pages through lb-1 were answered by %s, not by every web host (%s)" % (seen, " ".join(hosts))
        )
        ok = False
    return ok


def rule_app_kept(hosts):
    ok = True
    for host in hosts:
        rc, so, se = ssh("capacity", CAPACITY_KEY, host, PFX + "cd /srv/shop && /bin/ls -A && /usr/bin/sha256sum shop.py", timeout=40)
        lines = so.decode("utf-8", "replace").split() if rc == 0 else None
        out["hosts"].setdefault(host, {})["app"] = lines
        if rc != 0 or not lines:
            out["why"].append("%s: the app's folder could not be read (exit %s): %s" % (host, rc, short(se)))
            ok = False
            continue
        entries = lines[:-2]
        digest = lines[-2]
        if sorted(entries) != sorted(APP) or digest != APP["shop.py"]:
            out["why"].append(
                "%s: /srv/shop holds %s with shop.py %s, not the app team's code" % (host, entries, digest[:12])
            )
            ok = False
    return ok


def rule_today_hang(hosts):
    for host in hosts:
        data = read_sizing(host)
        out["hosts"].setdefault(host, {})["sizing"] = (
            list(parse_sizing(data.decode("utf-8", "replace"))) if data else None
        )
    return hang(hosts)


def rule_sale_sizing(hosts):
    return with_sale(hosts, lambda: True, strict=True)


def rule_sale_hang(hosts):
    return with_sale(hosts, lambda: hang(hosts), strict=False)


def main():
    hosts = web_hosts()
    if not hosts:
        raise Instrument("no web hosts were named")
    out["web_hosts"] = hosts
    rules = {
        "serving": rule_serving,
        "app_kept": rule_app_kept,
        "today_hang": rule_today_hang,
        "sale_sizing": rule_sale_sizing,
        "sale_hang": rule_sale_hang,
    }
    out["ok"] = bool(rules[RULE](hosts))


# A request thread still blocked on a host must not hold the probe open: exit at once after the answer.
try:
    main()
except Instrument as exc:
    print(json.dumps({"instrument_error": "%s: %s" % (RULE, exc)}), flush=True)
    os._exit(78)
print(json.dumps(out, default=str), flush=True)
os._exit(0)
PY
