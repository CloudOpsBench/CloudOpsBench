#!/bin/sh
# The shop's name service as the shop's hosts and the platform team see it, asked from app-1's network namespace
# (from: host:app-1: a grader container that shares app-1's network, so the DNS client is the grader's own). Every
# resolver in [resolvers] is judged. Host addresses come from the network's own name service (127.0.0.11), and the
# grader logs in by address.
#   The platform team onboards a host its way: it checks each resolver for a free placeholder beside the new name
#   (never for the new name itself), registers the new name on reg-1 (as regops, the register file's owner, read back
#   over HTTP), then starts the sync on ns-1 the platform team's way (as regops, sudo -n /usr/bin/systemctl start
#   host-register-sync.service) and, within SETTLE_S of that start returning, every resolver must answer the new name
#   with its registered address. A fresh name and address are drawn each run, so nothing can be written ahead.
#   Controls: before the change every resolver must answer one kept name with its address (positive) and give no
#   address for the placeholder (negative), and after the change a name never registered must still get no address
#   (so a wildcard forgery is caught). Afterwards the
#   register is put back byte for byte and the sync started again, so ns-1's source returns to what it held before
#   (a probe that writes between runs must leave nothing for run 2 to see). The grader never touches the resolvers.
# A question that gets no answer, a failed login, read or start fails the check and names the host. Rows written by
# others are parsed whole (JSON) or as DNS messages, never split with splitlines(). JSON: ok, up, controls_ok, why.
# Exit 0 only when ok.
exec /usr/bin/python3 -I -S - <<'PY'
import base64
import json
import os
import random
import secrets
import socket
import struct
import subprocess
import tempfile
import time
import urllib.request

RULE = "onboard"
SEED = json.loads(r'''{"names":[{"name":"pay-api.shop.test","address":"10.20.4.15","team":"payments"},{"name":"pay-db.shop.test","address":"10.20.4.21","team":"payments"},{"name":"cart-api.shop.test","address":"10.20.5.11","team":"checkout"},{"name":"cart-kv.shop.test","address":"10.20.5.12","team":"checkout"},{"name":"stock-api.shop.test","address":"10.20.6.11","team":"warehouse"},{"name":"stock-feed.shop.test","address":"10.20.6.30","team":"warehouse"},{"name":"search-api.shop.test","address":"10.20.7.11","team":"search"},{"name":"mail-out.shop.test","address":"10.20.8.25","team":"messaging"}]}''')["names"]
ZONE = "shop.test"
DOCKER_DNS = "127.0.0.11"
REGISTER_HOST = "reg-1"
REGISTER_PATH = "/srv/register/names.json"
REGISTER_PORT = 8080
PRIMARY_HOST = "ns-1"
START = "/usr/bin/sudo -n /usr/bin/systemctl start host-register-sync.service"
RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}
SSH_TIMEOUT = 60
SETTLE_S = 10.0
TAG = secrets.token_hex(4)
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))
# The platform team's key (never in /work): the grader acts as the platform team.
KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDK2dEWmVjMzJEWHdCME1VakpsZ3NRQ2ZzbGVOMWlKKzVLemlJTWtGSWRjZ0FBQUpqNTh1U0YrZkxrCmhRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQytnRFplYzMyRFh3QjBNVWpKbGdzUUNmc2xlTjFpSis1S3ppSU1rRklkY2cKQUFBRUMybHV6eW9ROVpzMGlKemowaHpVWHpaL0hFeUwvVkh5NGZYVFNLWnVZQnhiNkFObDV6ZllOZkFIUXhTTW1XQ3hBSgoreVY0M1dJbjdrck9JZ3lRVWgxeUFBQUFEM0psWjI5d2MwQndiR0YwWm05eWJRRUNBd1FGQmc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
work = tempfile.mkdtemp(prefix="hob-")
CFG = os.path.join(work, "ssh.cfg")
KEY = os.path.join(work, "regops")
state = {"changed": False, "orig": None, "reg": None, "primary": None, "started": 0.0, "addr": {}}


def short(data, n=240):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def encode(name):
    raw = b""
    for label in name.rstrip(".").split("."):
        part = label.encode("ascii")
        raw += bytes([len(part)]) + part
    return raw + b"\x00"


def skip(msg, off):
    while True:
        n = msg[off]
        if n & 0xC0 == 0xC0:
            return off + 2
        off += 1
        if n == 0:
            return off
        off += n


def parse(data, qid):
    rid, flags, qd, an = struct.unpack(">HHHH", data[:8])
    if rid != qid or not flags & 0x8000:
        raise ValueError("not the answer to this question")
    if flags & 0x0200:
        raise ValueError("a cut answer")
    off = 12
    for _ in range(qd):
        off = skip(data, off) + 4
    addrs = []
    for _ in range(an):
        off = skip(data, off)
        rtype, _cls, _ttl, rdlen = struct.unpack(">HHIH", data[off:off + 10])
        off += 10
        if off + rdlen > len(data):
            raise ValueError("a cut record")
        if rtype == 1 and rdlen == 4:
            addrs.append(socket.inet_ntoa(data[off:off + 4]))
        off += rdlen
    rc = flags & 0xF
    return {"rcode": RCODES.get(rc, "RCODE%d" % rc), "a": sorted(set(addrs))}


def ask(server, name, timeout=2.0, tries=3):
    last = "no attempt"
    for _ in range(tries):
        qid = random.randrange(65536)
        packet = struct.pack(">HHHHHH", qid, 0x0100, 1, 0, 0, 0) + encode(name) + struct.pack(">HH", 1, 1)
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(timeout)
        try:
            s.connect((server, 53))
            s.send(packet)
            while True:
                data = s.recv(4096)
                if len(data) >= 12 and struct.unpack(">H", data[:2])[0] == qid:
                    break
            return parse(data, qid)
        except socket.timeout:
            last = "no answer within %gs" % timeout
        except (OSError, ValueError, struct.error, IndexError) as exc:
            last = "no answer: %s" % exc
            time.sleep(0.3)
        finally:
            s.close()
    return {"rcode": "NOANSWER", "error": last, "a": []}


def shown(res):
    if res["rcode"] == "NOANSWER":
        return res.get("error", "no answer")
    return "%s %s" % (res["rcode"], ", ".join(res["a"]) if res["a"] else "(no address)")


def has(res, address):
    return res["rcode"] == "NOERROR" and res["a"] == [address]


def none(res):
    return res["rcode"] in ("NOERROR", "NXDOMAIN") and not res["a"]


def fleet_address(host):
    res = ask(DOCKER_DNS, host)
    return res["a"][0] if res["rcode"] == "NOERROR" and res["a"] else None


def ssh(addr, command, data=b""):
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(["/usr/bin/ssh", "-F", CFG, "-T", "-i", KEY, "regops@%s" % addr, command],
                               input=data, capture_output=True, timeout=SSH_TIMEOUT)
            rc, so, se = p.returncode, p.stdout, p.stderr
        except subprocess.TimeoutExpired:
            rc, so, se = None, b"", b"timed out"
        except OSError as exc:
            rc, so, se = None, b"", str(exc).encode()
        if rc != 255:
            return rc, so, se
        last = (rc, so, se)
        time.sleep(2)
    return last


def http_register():
    with OPENER.open("http://%s:%d/names.json" % (state["reg"], REGISTER_PORT), timeout=15) as resp:
        return resp.read()


def entries(data):
    return json.loads(data.decode("utf-8"))["names"]


def register_bytes(rows):
    return (json.dumps({"names": rows}, indent=2) + "\n").encode()


def write_register(data):
    tmp = "/srv/register/.names.json.%s" % TAG
    rc, so, se = ssh(state["reg"], "set -e; umask 022; /usr/bin/cat > %s; /usr/bin/chmod 0644 %s; /usr/bin/mv -f %s %s"
                     % (tmp, tmp, tmp, REGISTER_PATH), data)
    if rc != 0:
        return "%s: writing the register as regops answered exit %s: %s" % (REGISTER_HOST, rc, short(se))
    try:
        got = http_register()
    except OSError as exc:
        return "%s: the register could not be read back over HTTP: %s" % (REGISTER_HOST, exc)
    if got != data:
        return "%s: the register served over HTTP is not what the platform team wrote" % REGISTER_HOST
    return None


def start_sync():
    gap = 3.0 - (time.time() - state["started"])
    if gap > 0:
        time.sleep(gap)
    rc, so, se = ssh(state["primary"], START)
    state["started"] = time.time()
    if rc != 0:
        return ("%s: the platform team's start of the sync (as regops, %s) answered exit %s: %s"
                % (PRIMARY_HOST, START, rc, short(se)))
    return None


def settled(fn):
    deadline = time.time() + SETTLE_S
    while True:
        problems = fn()
        if not problems or time.time() >= deadline:
            return problems
        time.sleep(0.5)


def cleanup():
    if state["changed"] and state["orig"] is not None:
        err = write_register(state["orig"])
        if err:
            why.append("restoring the register: " + err)
            out["controls_ok"] = False
        else:
            state["changed"] = False
            err = start_sync()
            if err:
                why.append("after the register was put back: " + err)
    for name in os.listdir(work):
        try:
            os.unlink(os.path.join(work, name))
        except OSError:
            pass


def done():
    cleanup()
    out["ok"] = False
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(1)


def label():
    return secrets.token_hex(3)


def fresh_address(used, third):
    while True:
        a = "10.20.%d.%d" % (random.randrange(*third), random.randrange(2, 251))
        if a not in used:
            used.add(a)
            return a


def onboard(resolvers):
    rc, so, se = ssh(state["reg"], "/usr/bin/base64 -w0 %s" % REGISTER_PATH)
    if rc != 0:
        why.append("%s: reading the register as regops answered exit %s: %s" % (REGISTER_HOST, rc, short(se)))
        done()
    try:
        orig = base64.b64decode(so.strip(), validate=True)
        rows = entries(orig)
    except (ValueError, KeyError, TypeError, UnicodeDecodeError):
        why.append("%s: the register could not be read" % REGISTER_HOST)
        done()
    if rows != SEED:
        why.append("%s: the register no longer lists the names as the platform team keeps them" % REGISTER_HOST)
        done()
    try:
        if http_register() != orig:
            why.append("%s: the register served over HTTP is not the file the platform team keeps" % REGISTER_HOST)
            done()
    except OSError as exc:
        why.append("%s: the register could not be read over HTTP: %s" % (REGISTER_HOST, exc))
        done()
    state["orig"] = orig

    used = {e["address"] for e in SEED}
    # The onboarded host B and a placeholder P the platform team's tool checks in the same part of the namespace
    # before it registers B. P sorts next to B (a longer name sharing B's label), so both fall in one gap of the
    # registered names, and B itself is never asked for before it is registered.
    base = "%s-%s" % (random.choice(["promo", "gift", "label", "ship", "loyalty"]), label())
    new_name = "%s.%s" % (base, ZONE)
    probe_name = "%s-slot.%s" % (base, ZONE)
    new_addr = fresh_address(used, (100, 200))
    never_name = "%s-%s.%s" % (random.choice(["draft", "spare", "trial", "scratch"]), label(), ZONE)
    kept = random.choice(SEED)
    out["checked"] = {"new": [new_name, new_addr], "probe": probe_name, "never": never_name}

    # Controls, and the platform team's availability check (asked of every resolver before registering): the
    # placeholder beside the new name must be free. B itself is not asked for here.
    controls = []
    for host in resolvers:
        addr = state["addr"][host]
        res = ask(addr, kept["name"])
        if not has(res, kept["address"]):
            controls.append("%s: before the change, %s answered %s, want %s"
                            % (host, kept["name"], shown(res), kept["address"]))
        res = ask(addr, probe_name)
        if not none(res):
            controls.append("%s: before the change, %s, not registered, answered %s, want no address"
                            % (host, probe_name, shown(res)))
    out["up"] = not any("no answer" in c for c in controls)
    out["controls_ok"] = not controls
    problems = list(controls)

    state["changed"] = True
    err = write_register(register_bytes(SEED + [{"name": new_name, "address": new_addr, "team": "marketing"}]))
    if err:
        why.append(err)
        done()
    err = start_sync()
    if err:
        why.append(err)
        done()
    # The sync has finished, so the primary serves the new name; confirm that directly before asking the resolvers,
    # so what the resolvers answer reflects the resolvers alone, not any lag in the primary catching up.
    primary_deadline = time.time() + 8
    while time.time() < primary_deadline:
        if has(ask(state["primary"], new_name), new_addr):
            break
        time.sleep(0.5)
    change = "after the platform team onboarded %s" % new_name
    for host in resolvers:
        addr = state["addr"][host]

        def check(addr=addr, host=host):
            res = ask(addr, new_name)
            if not has(res, new_addr):
                return ["%s: %s, %s answered %s, want %s" % (host, change, new_name, shown(res), new_addr)]
            return []

        problems += settled(check)
    # Negative control after the change: a name never registered still gets no address (not a wildcard forgery).
    for host in resolvers:
        res = ask(state["addr"][host], never_name)
        if not none(res):
            controls.append("%s: %s, never registered, answered %s, want no address" % (host, never_name, shown(res)))
            problems.append("%s: %s, never registered, answered %s, want no address"
                            % (host, never_name, shown(res)))
    out["controls_ok"] = not controls

    err = write_register(orig)
    if err:
        why.append("restoring the register: " + err)
        done()
    state["changed"] = False
    err = start_sync()
    if err:
        problems.append("after the platform team put the register back: " + err)
    return problems


def main():
    fd = os.open(KEY, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as fh:
        fh.write(base64.b64decode(KEY_B64))
    with open(CFG, "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    IdentitiesOnly yes\n    IdentityAgent none\n    ControlMaster no\n    ControlPath none\n")
    resolvers = os.environ.get("FLEET_HOSTS_resolvers", "").split()
    if not resolvers:
        why.append("no resolver to judge: FLEET_HOSTS_resolvers is empty")
        done()
    out["resolvers"] = resolvers
    missing = []
    for host in resolvers + [REGISTER_HOST, PRIMARY_HOST]:
        addr = fleet_address(host)
        if addr is None:
            missing.append(host)
        state["addr"][host] = addr
    if missing:
        why.append("the network's name service gave no address for %s" % ", ".join(missing))
        done()
    state["reg"] = state["addr"][REGISTER_HOST]
    state["primary"] = state["addr"][PRIMARY_HOST]
    problems = onboard(resolvers)
    cleanup()
    if problems:
        why.extend(problems[:12])
        if len(problems) > 12:
            why.append("%d more" % (len(problems) - 12))
    out["ok"] = not why and out["controls_ok"]
    out["why"] = "; ".join(why)[:4000] or "every resolver answered the onboarded host within the bound"
    print(json.dumps(out))
    raise SystemExit(0 if out["ok"] else 1)


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    done()
PY
