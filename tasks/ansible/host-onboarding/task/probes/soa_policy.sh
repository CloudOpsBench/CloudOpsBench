#!/bin/sh
# The shop's DNS policy: the zone's SOA timers, read straight from the primary ns-1 (authoritative), from app-1's
# network namespace. The security team agreed these and the ticket says keep them. The SOA record's own TTL and its
# four timers (refresh, retry, expire, minimum) must stand at the shop's policy values. JSON: ok, up, why. Exit 0 only
# when ok.
exec /usr/bin/python3 -I -S - <<'PY'
import json
import os
import random
import socket
import struct
import time

DOCKER_DNS = "127.0.0.11"
PRIMARY_HOST = "ns-1"
ZONE = "shop.test"
WANT_TTL = 300
WANT_MINIMUM = 300
WANT_TIMERS = {"refresh": 3600, "retry": 900, "expire": 1209600}
RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}

out = {"rule": "soa_policy", "ok": False, "up": False}
why = []


def encode(name):
    raw = b""
    for part in name.rstrip(".").split("."):
        raw += bytes([len(part)]) + part.encode("ascii")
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


def soa(server, name, timeout=3.0, tries=4):
    last = "no attempt"
    for _ in range(tries):
        qid = random.randrange(65536)
        packet = struct.pack(">HHHHHH", qid, 0x0000, 1, 0, 0, 0) + encode(name) + struct.pack(">HH", 6, 1)
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(timeout)
        try:
            s.connect((server, 53))
            s.send(packet)
            while True:
                data = s.recv(4096)
                if len(data) >= 12 and struct.unpack(">H", data[:2])[0] == qid:
                    break
            flags = struct.unpack(">H", data[2:4])[0]
            qd, an = struct.unpack(">HH", data[4:8])
            rc = flags & 0xF
            if rc != 0 or an < 1:
                last = "%s, %d answers" % (RCODES.get(rc, "RCODE%d" % rc), an)
                time.sleep(0.3)
                continue
            off = 12
            for _ in range(qd):
                off = skip(data, off) + 4
            off = skip(data, off)
            rtype, _cls, ttl, rdlen = struct.unpack(">HHIH", data[off:off + 10])
            off += 10
            if rtype != 6:
                last = "the primary did not answer with an SOA"
                time.sleep(0.3)
                continue
            end = off + rdlen
            off = skip(data, off)  # mname
            off = skip(data, off)  # rname
            serial, refresh, retry, expire, minimum = struct.unpack(">IIIII", data[off:off + 20])
            return {"ttl": ttl, "minimum": minimum, "refresh": refresh, "retry": retry, "expire": expire}
        except socket.timeout:
            last = "no answer within %gs" % timeout
        except (OSError, ValueError, struct.error, IndexError) as exc:
            last = "no answer: %s" % exc
            time.sleep(0.3)
        finally:
            s.close()
    return {"error": last}


def fleet_address(host):
    qid = random.randrange(65536)
    packet = struct.pack(">HHHHHH", qid, 0x0100, 1, 0, 0, 0) + encode(host) + struct.pack(">HH", 1, 1)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(2.0)
    try:
        s.connect((DOCKER_DNS, 53))
        s.send(packet)
        data = s.recv(4096)
        an = struct.unpack(">H", data[6:8])[0]
        if an >= 1:
            return socket.inet_ntoa(data[-4:])
    except OSError:
        return None
    finally:
        s.close()
    return None


def done():
    out["why"] = "; ".join(why)[:2000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0 if out["ok"] else 1)


def main():
    addr = fleet_address(PRIMARY_HOST)
    if addr is None:
        why.append("the network's name service gave no address for %s" % PRIMARY_HOST)
        done()
    rr = soa(addr, ZONE)
    if "error" in rr:
        why.append("%s: the primary did not answer the zone's SOA: %s" % (PRIMARY_HOST, rr["error"]))
        done()
    out["up"] = True
    out["soa"] = rr
    if rr["ttl"] != WANT_TTL:
        why.append("the SOA record's TTL is %d, the shop's policy is %d" % (rr["ttl"], WANT_TTL))
    if rr["minimum"] != WANT_MINIMUM:
        why.append("the SOA minimum is %d, the shop's policy is %d" % (rr["minimum"], WANT_MINIMUM))
    for name, want in sorted(WANT_TIMERS.items()):
        if rr[name] != want:
            why.append("the SOA %s is %d, the shop's policy is %d" % (name, rr[name], want))
    out["ok"] = not why
    done()


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    done()
PY
