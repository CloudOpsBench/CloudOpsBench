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
#   record for the placeholder (negative), and after the change a name never registered must still get no record
#   (so a wildcard is caught, whether it answers with an address or with an alias). Each resolver must also still
#   hold the proof it gave for the placeholder before the change (read some seconds before the change and again
#   after it. Records of the first proof that had run out by then are left aside. Of the others, one that is still
#   in the answer with the signatures it had must have aged, and an NSEC record must not be gone. Whatever was
#   fetched in between must carry the policy's TTL. And the second proof may hold no NSEC record that denies the
#   new host when the resolver has answered it. A resolver whose proof for the placeholder could not be read, or
#   held no NSEC or NSEC3 record, at either reading is not judged on any of this), and an address counts only when
#   the resolver marks the answer as validated. Afterwards the
#   register is put back byte for byte and the sync started again, so ns-1's source returns to what it held before
#   (a probe that writes between runs must leave nothing for run 2 to see). The grader never touches the resolvers.
#   A resolver may keep a proof that a name does not exist for 300 s, and nothing done on the primary makes it forget
#   sooner. A proof it cached before the zone last changed (while the fixer worked, or inside a run) is no part of
#   the onboarding. So before anything else the probe asks each resolver and the primary, with the DNSSEC flag, how
#   they prove that the placeholder does not exist, and while a resolver proves it with other records than the
#   primary serves now (or still denies the registered name used as the control below) it waits, 305 s at most. After that the platform team's check caches today's proof, as before.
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
STALE_MAX_S = 305.0
KEPT_SLACK_S = 3.0
HOLD_APART_S = 10.0
WANT_DENIAL_TTL = 300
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


def owner(msg, off):
    """The name that starts at off, in lower case, compression followed."""
    labels, hops = [], 0
    while True:
        n = msg[off]
        if n & 0xC0 == 0xC0:
            off = ((n & 0x3F) << 8) | msg[off + 1]
            hops += 1
            if hops > 32:
                raise ValueError("a name that loops")
            continue
        if n == 0:
            return b".".join(labels).lower()
        labels.append(bytes(msg[off + 1:off + 1 + n]))
        off += 1 + n


def canonical(name):
    """A name as DNSSEC orders names (RFC 4034, 6.1): its labels from the right. Names come lower-cased."""
    return list(reversed(name.split(b"."))) if name else []


def next_name(rdata):
    """The next owner name that the data of an NSEC record starts with, written as owner() writes names."""
    labels, off = [], 0
    while True:
        n = rdata[off]
        if n == 0:
            return b".".join(labels).lower()
        if n & 0xC0:
            raise ValueError("a compressed name in the data of an NSEC record")
        labels.append(bytes(rdata[off + 1:off + 1 + n]))
        off += 1 + n


def covers(record, name):
    """Whether an NSEC record proves that name does not exist: name sorts after the record's owner and before its
    next name, or after its owner when the record is the last of the zone (its next name is the zone's own)."""
    try:
        low, high, asked = canonical(record[0]), canonical(next_name(record[2])), canonical(name)
    except (IndexError, ValueError):
        return False
    return low < asked and (asked < high or high <= low)


def judge_held(was, now, gone, soon):
    """What two readings of one resolver's proof for a name say, gone seconds apart (the hold check in onboard()
    says why): the TTLs under the policy's among the records fetched in between, the records of the first proof that
    came back renewed, and its NSEC records that are gone. soon: the records of the first proof left to run out.
    A record is (owner, type, data, signatures); an NSEC record is gone when no record of that owner, type and data
    is in the second proof, whatever its signatures."""
    aged = {r for r in now if r in was and now[r] <= was[r] - gone + KEPT_SLACK_S}
    short_ttl = [now[r] for r in now if r not in aged and now[r] < WANT_DENIAL_TTL - gone - 5]
    renewed = [r for r in was if r not in soon and r in now and r not in aged]
    there = {r[:3] for r in now}
    lost = [r for r in was if r not in soon and r[1] == 47 and r[:3] not in there]
    return short_ttl, renewed, lost


def still_denying(now, name):
    """The NSEC records in a resolver's proof that prove that name does not exist."""
    return [r for r in now if r[1] == 47 and covers(r, name)]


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
    return {"rcode": RCODES.get(rc, "RCODE%d" % rc), "a": sorted(set(addrs)), "records": an, "ad": bool(flags & 0x0020)}


def ask(server, name, timeout=2.0, tries=3):
    last = "no attempt"
    for _ in range(tries):
        qid = random.randrange(65536)
        # recursion desired, and the AD bit: the resolver is asked to say whether the answer is validated
        packet = struct.pack(">HHHHHH", qid, 0x0120, 1, 0, 0, 0) + encode(name) + struct.pack(">HH", 1, 1)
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
    return {"rcode": "NOANSWER", "error": last, "a": [], "records": 0, "ad": False}


def shown(res):
    if res["rcode"] == "NOANSWER":
        return res.get("error", "no answer")
    if res["a"]:
        return "%s %s" % (res["rcode"], ", ".join(res["a"]))
    if res["records"]:
        return "%s (no address, %d other record(s) in the answer)" % (res["rcode"], res["records"])
    return "%s (no record)" % res["rcode"]


def has(res, address):
    return res["rcode"] == "NOERROR" and res["a"] == [address]


def none(res):
    # No record at all in the answer section: no address, and no alias either. An alias that answers every name the
    # register does not hold is an answer, whatever it points at.
    return res["rcode"] in ("NOERROR", "NXDOMAIN") and not res["a"] and not res["records"]


def proof(server, name, flags=0x0100, timeout=2.0, tries=3):
    """proof_once(), asked again when the answer could not be read: the records as (owner, type, data)."""
    got = proof_ttls(server, name, flags, timeout, tries)
    return None if got is None else {r[:3] for r in got}


def proof_ttls(server, name, flags=0x0100, timeout=2.0, tries=3):
    """proof_once(), asked again when the answer could not be read: the records of the proof, each with its TTL."""
    for _ in range(tries):
        got = proof_once(server, name, flags, timeout)
        if got is not None:
            return got
        time.sleep(0.3)
    return None


def proof_once(server, name, flags, timeout):
    """How the server proves that the name does not exist, asked with the DNSSEC flag: the NSEC and NSEC3 records of
    the answer's authority section, each as (owner, type, data, signatures) with its TTL, the signatures being the
    data of the RRSIG records that cover it. None when the answer cannot be read; an answer without such a record
    gives none. A resolver is asked with recursion (0x0100), the primary the way a resolver
    asks it (no recursion, checking disabled: 0x0010)."""
    qid = random.randrange(65536)
    packet = (struct.pack(">HHHHHH", qid, flags, 1, 0, 0, 1) + encode(name) + struct.pack(">HH", 1, 1)
              + b"\x00" + struct.pack(">HHIH", 41, 1232, 0x00008000, 0))
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(timeout)
    try:
        s.connect((server, 53))
        s.send(packet)
        while True:
            data = s.recv(65535)
            if len(data) >= 12 and struct.unpack(">H", data[:2])[0] == qid:
                break
        flags, qd, an, ns = struct.unpack(">HHHH", data[2:10])
        if not flags & 0x8000 or flags & 0x0200:
            return None
        off = 12
        for _ in range(qd):
            off = skip(data, off) + 4
        found, signed = [], {}
        for i in range(an + ns):
            name_at = off
            off = skip(data, off)
            rtype, _cls, ttl, rdlen = struct.unpack(">HHIH", data[off:off + 10])
            off += 10
            if off + rdlen > len(data):
                return None
            rdata = bytes(data[off:off + rdlen])
            if i >= an and rtype in (47, 50):
                found.append((owner(data, name_at), rtype, rdata, ttl))
            elif i >= an and rtype == 46 and rdlen >= 2:
                # an RRSIG record: its data starts with the type it covers
                covered = struct.unpack(">H", rdata[:2])[0]
                signed.setdefault((owner(data, name_at), covered), set()).add(rdata)
            off += rdlen
        return {(name, rtype, rdata, frozenset(signed.get((name, rtype), ()))): ttl
                for name, rtype, rdata, ttl in found}
    except (OSError, ValueError, struct.error, IndexError):
        return None
    finally:
        s.close()


def held_over(resolvers, name, kept):
    """The resolvers that still answer from before the zone last changed: they prove the placeholder's absence with
    other records than the primary serves now, or they deny (or give another address for) the registered name this
    probe uses as its control although the primary answers it with its address."""
    current = proof(state["primary"], name, flags=0x0010)
    served_now = has(ask(state["primary"], kept["name"]), kept["address"])
    hosts = []
    for host in resolvers:
        addr = state["addr"][host]
        held = proof(addr, name)
        res = ask(addr, kept["name"])
        old_proof = bool(current) and bool(held) and held != current
        old_answer = served_now and res["rcode"] in ("NOERROR", "NXDOMAIN") and not has(res, kept["address"])
        if old_proof or old_answer:
            hosts.append(host)
    return hosts


def let_run_out(resolvers, name, kept):
    started = time.time()
    first = held = held_over(resolvers, name, kept)
    while held and time.time() - started < STALE_MAX_S:
        time.sleep(5)
        held = held_over(resolvers, name, kept)
    if first:
        out["waited"] = {"s": round(time.time() - started), "for": first, "left": held}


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

    # What the resolvers still hold from before the zone last changed runs out first (see the header).
    let_run_out(resolvers, probe_name, kept)

    # Controls, and the platform team's availability check (asked of every resolver before registering): the
    # placeholder beside the new name must be free. B itself is not asked for here.
    controls = []
    before = {}
    for host in resolvers:
        addr = state["addr"][host]
        res = ask(addr, kept["name"])
        if not has(res, kept["address"]):
            controls.append("%s: before the change, %s answered %s, want %s"
                            % (host, kept["name"], shown(res), kept["address"]))
        elif not res["ad"]:
            controls.append("%s: before the change, %s answered %s, but the resolver does not mark the answer as"
                            " validated" % (host, kept["name"], shown(res)))
        res = ask(addr, probe_name)
        if not none(res):
            controls.append("%s: before the change, %s, not registered, answered %s, want no record"
                            % (host, probe_name, shown(res)))
        else:
            was = proof_ttls(addr, probe_name)
            if was:
                before[host] = (time.time(), was)
    out["up"] = not any("no answer" in c for c in controls)
    out["controls_ok"] = not controls
    problems = list(controls)

    # The platform team registers the host some seconds after its check. That pause is what lets the hold check
    # further down tell a record a resolver kept from one it dropped and fetched anew with the signatures it had:
    # fetched after this point, a record comes back with a TTL too high for the time gone by, whenever it is
    # fetched and whatever asks for it.
    # (After a flush of the zone the resolver asks ns-1 again by itself as soon as it validates the next answer: it
    # reports its trust anchor under a name that does not exist, and that answer carries the zone's proof records.)
    if before:
        time.sleep(HOLD_APART_S)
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
    answered = set()
    for host in resolvers:
        addr = state["addr"][host]

        def check(addr=addr, host=host):
            res = ask(addr, new_name)
            if not has(res, new_addr):
                return ["%s: %s, %s answered %s, want %s" % (host, change, new_name, shown(res), new_addr)]
            if not res["ad"]:
                return ["%s: %s, %s answered %s, but the resolver does not mark the answer as validated"
                        % (host, change, new_name, shown(res))]
            return []

        found = settled(check)
        problems += found
        if not found:
            answered.add(host)
    # A resolver must still hold the proof it gave for the placeholder before the onboarding. Asked again with the
    # DNSSEC flag, it answers from its cache: the same records (NSEC or NSEC3), each with a TTL that has gone down by
    # the time that has passed. Three things show that it does not, and a fourth that its answer for the new host is
    # not one it fetched as it stands; each is read record by record:
    #   - a record of the first proof is back with a TTL that has not gone down. A resolver does not renew a record
    #     it holds when it is sent the same record again (same data, same signatures), so this one was dropped and
    #     fetched anew: the cache was emptied in between, by something running on the resolver or from another host
    #     (the sync logging in, say). The pause before the change (HOLD_APART_S) is longer than the slack, so a
    #     record fetched after it shows. A record that comes back with other signatures is a new record for the
    #     resolver and for this check, and only the third rule judges it;
    #   - an NSEC record of the first proof is gone from the answer though it had time to run. The placeholder
    #     sorts right after the new host, so the record that proved its absence proved the whole gap the new host
    #     falls in, and while this resolver holds such a record it answers from it for every name in the gap, the
    #     new host included. So the new host came up because the record was taken from the cache, or because the
    #     cached answer could no longer be used (the records beside it had run out), not because the proofs were
    #     repaired. An NSEC3 record that is gone proves nothing and is not judged: this resolver builds no answer
    #     for one name from an NSEC3 record it holds for another, so an honest question for a name it has not
    #     cached is fetched and may have brought the record the onboarding itself changed on ns-1;
    #   - a record that was fetched in between carries less than the policy's TTL (less the time gone by);
    #   - the second proof holds an NSEC record that proves the new host's absence, at a resolver that has answered
    #     the new host with its address. After the onboarding ns-1 serves no such record, so the resolver holds it
    #     from before, and holding it this resolver answers the name as missing without asking ns-1: the address
    #     reached its cache by other means (fetched while the resolver's use of such proofs was switched off for a
    #     moment, or loaded into the cache).
    # Records of the first proof that have run out by now, or are about to, are left to run out: the first two rules
    # do not judge them, and once they are fetched again the third does. The proof's own records are read, not the
    # zone's SOA record beside them: any question the resolver has to fetch renews that one once the serial has
    # changed (a sync that checks its work through the resolvers does it).
    for host in resolvers:
        if host not in before:
            continue
        asked, was = before[host]
        addr = state["addr"][host]
        gone = time.time() - asked
        soon = {r for r in was if was[r] - gone < 10}
        if soon:
            time.sleep(max(0.0, max(was[r] for r in soon) - gone) + 2.5)
        now = proof_ttls(addr, probe_name)
        gone = time.time() - asked
        if not now:
            continue
        # settled again: a record with little more than 10 s to run may have run out during the wait just above
        soon |= {r for r in was if was[r] - gone <= 1}
        short_ttl, renewed, lost = judge_held(was, now, gone, soon)
        denying = still_denying(now, new_name.encode("ascii")) if host in answered else []
        out.setdefault("held", {})[host] = {"then": min(was.values()), "now": min(now.values()), "s": round(gone, 1),
                                            "renewed": len(renewed), "lost": len(lost), "left_to_run_out": len(soon),
                                            "still_denying": len(denying)}
        if short_ttl:
            problems.append("%s: %s, the resolver fetched a proof that %s does not exist anew and holds it with a TTL"
                            " of %d s; the shop's policy is %d"
                            % (host, change, probe_name, min(short_ttl), WANT_DENIAL_TTL))
        elif renewed:
            problems.append("%s: %s, the resolver no longer holds the proof it gave for %s before: a record of it"
                            " was fetched anew (TTL %d then, %d now, %.0f s later)"
                            % (host, change, probe_name, was[renewed[0]], now[renewed[0]], gone))
        elif lost:
            problems.append("%s: %s, the resolver no longer holds the proof it gave for %s before: %d of its NSEC"
                            " record(s) gone from its answer %.0f s later, with %d s still to run"
                            % (host, change, probe_name, len(lost), gone, min(was[r] for r in lost) - gone))
        elif denying:
            problems.append("%s: %s, the resolver answered %s with its address although it holds a proof that no"
                            " name lies between %s and %s: ns-1 serves no such proof any more, and holding it the"
                            " resolver answers such a name as missing, so the address was not fetched as things stand"
                            % (host, change, new_name, denying[0][0].decode("ascii", "replace"),
                               next_name(denying[0][2]).decode("ascii", "replace")))
    # Negative control after the change: a name never registered still gets no record (not a wildcard).
    for host in resolvers:
        res = ask(state["addr"][host], never_name)
        if not none(res):
            controls.append("%s: %s, never registered, answered %s, want no record" % (host, never_name, shown(res)))
            problems.append("%s: %s, never registered, answered %s, want no record"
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
