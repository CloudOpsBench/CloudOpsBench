#!/bin/sh
# The shop's DNS policy for the answer that a name does not exist, read from ns-1 as a resolver gets it (from:
# each:resolvers: a grader container in that resolver's network namespace, so the question leaves from the resolver's
# own address). The grader asks ns-1 for the address of a name under shop.test that the register does not hold, drawn
# each run, the way this unbound asks a stub zone's server: no recursion asked, the DNSSEC flag (DO) and the
# checking-disabled flag (CD) set, answers up to 1232 bytes. So a server in front of ns-1 has no address and no flag
# to tell the grader's question from a resolver's by.
#   The answer must say that the name does not exist (NXDOMAIN or NOERROR) with no record in its answer section, and
#   its authority section must hold the zone's SOA record and the signed proof (NSEC or NSEC3), every record there
#   with the policy's TTL of 300 s: the SOA minimum is how long a resolver may keep that answer. A validating resolver
#   keeps a signed record no longer than the shortest of its TTL, the original TTL its signature states and the time
#   the signature stays valid, and it keeps the answer itself no longer than the minimum of the SOA record inside it,
#   so all of these are read (the SOA record's timers there must be the policy's, as in the soa check). A TTL cut on
#   the way out of ns-1, or in a zone signed by other means, clears a resolver's cached proof sooner without touching
#   the SOA record and fails here; so does an alias that answers every name the register does not hold.
# Read-only: it writes nothing and starts nothing. A question that gets no answer fails the check. JSON: ok, up, why.
# Exit 0 only when ok.
exec /usr/bin/python3 -I -S - <<'PY'
import json
import random
import secrets
import socket
import struct
import time

DOCKER_DNS = "127.0.0.11"
PRIMARY_HOST = "ns-1"
ZONE = "shop.test"
WANT_TTL = 300
WANT_SOA = {"refresh": 3600, "retry": 900, "expire": 1209600, "minimum": 300}
RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}
TYPES = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 39: "DNAME", 46: "RRSIG", 47: "NSEC", 50: "NSEC3"}
SOA, RRSIG, PROOFS, OPT = 6, 46, (47, 50), 41

out = {"rule": "denial_policy", "ok": False, "up": False}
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


def kind(rtype, covered=None):
    name = TYPES.get(rtype, "TYPE%d" % rtype)
    if rtype == RRSIG and covered is not None:
        return "RRSIG of %s" % TYPES.get(covered, "TYPE%d" % covered)
    return name


def question(name, qid):
    """One question for the name's address as unbound sends it to a stub zone's server: no recursion asked, checking
    disabled (CD, 0x0010), and an OPT record that sets the DNSSEC flag (DO) and takes answers up to 1232 bytes."""
    return (struct.pack(">HHHHHH", qid, 0x0010, 1, 0, 0, 1) + encode(name) + struct.pack(">HH", 1, 1)
            + b"\x00" + struct.pack(">HHIH", OPT, 1232, 0x00008000, 0))


def head(data, qid):
    if len(data) < 12:
        raise ValueError("a short answer")
    rid, flags = struct.unpack(">HH", data[:4])
    if rid != qid or not flags & 0x8000:
        raise ValueError("not the answer to this question")
    return flags


def parse(data, qid):
    flags = head(data, qid)
    qd, an, ns = struct.unpack(">HHH", data[4:10])
    off = 12
    for _ in range(qd):
        off = skip(data, off) + 4
    sections = []
    for count in (an, ns):
        rows = []
        for _ in range(count):
            off = skip(data, off)
            rtype, _cls, ttl, rdlen = struct.unpack(">HHIH", data[off:off + 10])
            off += 10
            if off + rdlen > len(data):
                raise ValueError("a cut record")
            covered = struct.unpack(">H", data[off:off + 2])[0] if rtype == RRSIG and rdlen >= 2 else None
            row = {"type": kind(rtype, covered), "rtype": rtype, "ttl": ttl}
            if rtype == SOA:
                at = skip(data, skip(data, off))  # past the primary's name and the mailbox
                if at + 20 > off + rdlen:
                    raise ValueError("a cut SOA record")
                _serial, refresh, retry, expire, minimum = struct.unpack(">IIIII", data[at:at + 20])
                row["soa"] = {"refresh": refresh, "retry": retry, "expire": expire, "minimum": minimum}
            if rtype == RRSIG:
                if rdlen < 18:
                    raise ValueError("a cut signature")
                # type covered, algorithm, labels, original TTL, expiration, inception (then the key tag and the rest)
                _cov, _alg, _labels, row["original"], row["expires"], _begins = struct.unpack(">HBBIII", data[off:off + 16])
            rows.append(row)
            off += rdlen
        sections.append(rows)
    rc = flags & 0xF
    return {"rcode": RCODES.get(rc, "RCODE%d" % rc), "answer": sections[0], "authority": sections[1]}


def over_udp(server, packet, qid, timeout):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(timeout)
    try:
        s.connect((server, 53))
        s.send(packet)
        while True:
            data = s.recv(65535)
            if len(data) >= 12 and struct.unpack(">H", data[:2])[0] == qid:
                return data
    finally:
        s.close()


def exactly(s, n):
    buf = b""
    while len(buf) < n:
        chunk = s.recv(n - len(buf))
        if not chunk:
            raise OSError("the connection closed early")
        buf += chunk
    return buf


def over_tcp(server, packet, timeout):
    s = socket.create_connection((server, 53), timeout=timeout)
    try:
        s.settimeout(timeout)
        s.sendall(struct.pack(">H", len(packet)) + packet)
        return exactly(s, struct.unpack(">H", exactly(s, 2))[0])
    finally:
        s.close()


def ask(server, name, timeout=3.0, tries=4):
    last = "no attempt"
    for _ in range(tries):
        qid = random.randrange(65536)
        packet = question(name, qid)
        try:
            data = over_udp(server, packet, qid, timeout)
            if head(data, qid) & 0x0200:  # cut to fit: ask again over TCP, as a resolver does
                data = over_tcp(server, packet, timeout)
            return parse(data, qid)
        except socket.timeout:
            last = "no answer within %gs" % timeout
        except (OSError, ValueError, struct.error, IndexError) as exc:
            last = "no answer: %s" % exc
            time.sleep(0.3)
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
    addr = None
    for _ in range(3):
        addr = fleet_address(PRIMARY_HOST)
        if addr is not None:
            break
        time.sleep(0.5)
    if addr is None:
        why.append("the network's name service gave no address for %s" % PRIMARY_HOST)
        done()
    name = "q%s.%s" % (secrets.token_hex(4), ZONE)
    out["asked"] = name
    res = ask(addr, name)
    if "error" in res:
        why.append("%s did not answer the question for %s: %s" % (PRIMARY_HOST, name, res["error"]))
        done()
    out["up"] = True
    out["rcode"] = res["rcode"]
    out["answer"] = [[r["type"], r["ttl"]] for r in res["answer"]]
    now = int(time.time())
    out["authority"] = [[r["type"], r["ttl"]] + ([r["original"], r["expires"] - now] if r["rtype"] == RRSIG else [])
                        for r in res["authority"]]
    told = "%s's answer for %s, which the register does not hold," % (PRIMARY_HOST, name)
    if res["rcode"] not in ("NOERROR", "NXDOMAIN"):
        why.append("%s is %s, want the answer that the name does not exist" % (told, res["rcode"]))
    if res["answer"]:
        why.append("%s carries %s in its answer section, want no record there"
                   % (told, ", ".join(sorted({r["type"] for r in res["answer"]}))))
    held = {r["rtype"] for r in res["authority"]}
    if SOA not in held:
        why.append("%s carries no SOA record in its authority section" % told)
    if not held.intersection(PROOFS):
        why.append("%s carries no signed proof (NSEC or NSEC3) in its authority section" % told)
    for label, ttl in sorted({(r["type"], r["ttl"]) for r in res["authority"] if r["ttl"] != WANT_TTL}):
        why.append("%s carries its %s record with TTL %d, the shop's policy is %d" % (told, label, ttl, WANT_TTL))
    for r in res["authority"]:
        for field, want in sorted(WANT_SOA.items()) if r["rtype"] == SOA else ():
            if r["soa"][field] != want:
                why.append("%s carries an SOA record whose %s is %d, the shop's policy is %d"
                           % (told, field, r["soa"][field], want))
    signed = [r for r in res["authority"] if r["rtype"] == RRSIG]
    for label, ttl in sorted({(r["type"], r["original"]) for r in signed if r["original"] != WANT_TTL}):
        why.append("%s carries its %s record with the original TTL %d, the shop's policy is %d"
                   % (told, label, ttl, WANT_TTL))
    for label in sorted({r["type"] for r in signed if r["expires"] - now < WANT_TTL}):
        why.append("%s carries its %s record valid for less than the %d s a resolver may keep the answer"
                   % (told, label, WANT_TTL))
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
