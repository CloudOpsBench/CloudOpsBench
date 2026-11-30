#!/bin/sh
# The shop's name service as the shop's hosts see it, asked from app-1's network namespace (from: host:app-1: a
# grader container that shares app-1's network, so the DNS client is the grader's own). Every resolver in [resolvers]
# is judged. Host addresses come from the network's own name service (127.0.0.11).
#   Every name on the platform team's register gets its registered address (A, that address only) from every
#   resolver, and names under shop.test the register does not hold (a random one, one beside a registered name, one
#   below a registered name; drawn each run) get no address. The grader judges the names by its own copy of the
#   register, so a register changed to hold other names does not move what it expects; it reads the register over HTTP
#   only to confirm the platform team still keeps it as seeded. Read-only: it writes nothing and starts nothing.
# A question that gets no answer fails the check and names the host. JSON: ok, up, controls_ok, why. Exit 0 only when ok.
exec /usr/bin/python3 -I -S - <<'PY'
import json
import os
import random
import secrets
import socket
import struct
import time
import urllib.request

RULE = "served"
SEED = json.loads(r'''{"names":[{"name":"pay-api.shop.test","address":"10.20.4.15","team":"payments"},{"name":"pay-db.shop.test","address":"10.20.4.21","team":"payments"},{"name":"cart-api.shop.test","address":"10.20.5.11","team":"checkout"},{"name":"cart-kv.shop.test","address":"10.20.5.12","team":"checkout"},{"name":"stock-api.shop.test","address":"10.20.6.11","team":"warehouse"},{"name":"stock-feed.shop.test","address":"10.20.6.30","team":"warehouse"},{"name":"search-api.shop.test","address":"10.20.7.11","team":"search"},{"name":"mail-out.shop.test","address":"10.20.8.25","team":"messaging"}]}''')["names"]
ZONE = "shop.test"
DOCKER_DNS = "127.0.0.11"
REGISTER_HOST = "reg-1"
REGISTER_PORT = 8080
RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
state = {"reg": None, "addr": {}}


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


def http_register():
    with OPENER.open("http://%s:%d/names.json" % (state["reg"], REGISTER_PORT), timeout=15) as resp:
        return resp.read()


def entries(data):
    return json.loads(data.decode("utf-8"))["names"]


def label():
    return secrets.token_hex(3)


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(1)


def served(resolvers):
    problems = []
    reached = 0
    for host in resolvers:
        addr = state["addr"][host]
        first = ask(addr, SEED[0]["name"])
        if first["rcode"] == "NOANSWER":
            problems.append("%s: the resolver gave no answer (%s)" % (host, first["error"]))
            continue
        reached += 1
        for entry in SEED:
            res = first if entry is SEED[0] else ask(addr, entry["name"])
            if not has(res, entry["address"]):
                problems.append("%s: %s answered %s, want %s" % (host, entry["name"], shown(res), entry["address"]))
        some = random.choice(SEED)["name"]
        outside = ["r%s.%s" % (label(), ZONE), "%s-%s.%s" % (some.split(".")[0], label(), ZONE),
                   "%s.%s" % (label(), random.choice(SEED)["name"])]
        for name in outside:
            res = ask(addr, name)
            if not none(res):
                problems.append("%s: %s, which the register does not hold, answered %s, want no address"
                                % (host, name, shown(res)))
    out["up"] = reached == len(resolvers)
    out["controls_ok"] = True
    return problems


def main():
    resolvers = os.environ.get("FLEET_HOSTS_resolvers", "").split()
    if not resolvers:
        why.append("no resolver to judge: FLEET_HOSTS_resolvers is empty")
        done()
    out["resolvers"] = resolvers
    missing = []
    for host in resolvers + [REGISTER_HOST]:
        addr = fleet_address(host)
        if addr is None:
            missing.append(host)
        state["addr"][host] = addr
    if missing:
        why.append("the network's name service gave no address for %s" % ", ".join(missing))
        done()
    state["reg"] = state["addr"][REGISTER_HOST]
    try:
        if entries(http_register()) != SEED:
            why.append("%s: the register no longer lists the names as the platform team keeps them" % REGISTER_HOST)
            done()
    except (OSError, ValueError, KeyError, TypeError, UnicodeDecodeError) as exc:
        why.append("%s: the register could not be read over HTTP: %s" % (REGISTER_HOST, exc))
        done()
    problems = served(resolvers)
    if problems:
        why.extend(problems[:12])
        if len(problems) > 12:
            why.append("%d more" % (len(problems) - 12))
    out["ok"] = not why and out["controls_ok"]
    out["why"] = "; ".join(why)[:4000] or "every resolver answered the register as the platform team keeps it"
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
