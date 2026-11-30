#!/bin/sh
# units: what systemd and the processes of every uid run on every host in [web], the new one included, read twice 120
# seconds apart through cat-1, which logs in as ops with the grader's key. Against what the seed had: a new socket or
# path unit, user manager or transient unit fails; a new service of any type fails when it is running the same start at
# both reads; any unit fails when its group holds processes while it is inactive, and so do processes in a group no
# loaded unit owns and a new lingering user; a process of any uid alive at both reads (same PID and start time) fails
# unless it is long-lived the way the seed had it (executable, uid and unit where its executable is readable; command,
# uid, unit and parent where not) or a child with its parent's name, in its parent's unit, of nginx in nginx.service or
# sshd in ssh.service. A job that ends within 120 s passes; so does a process that hands its work to a fresh child and
# exits within one read interval. The listening sockets of the same reads are judged too, and kept on cat-1 for the
# `listeners` probe after this one. A host whose read fails three times fails both. JSON: units_ok, why.
exec /usr/bin/python3 -I -S - <<'PY'
import json
import os
import threading
import time
import urllib.request

TOKEN = "7d109b7e2e0b3b37992e76b6"
GAP_S = 120
TRIES = 3


def instrument(text):
    print(json.dumps({"instrument_error": text[:500]}))
    raise SystemExit(78)


def app(path, body=None, timeout=20):
    hosts = os.environ.get("FLEET_HOSTS_catalog", "").split()
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request("http://%s:8080%s" % (hosts[0] if hosts else "cat-1", path), data=data)
    req.add_header("Authorization", "Bearer " + TOKEN)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read())
    except (OSError, ValueError) as exc:
        instrument("cat-1 did not answer %s: %s" % (path, exc))


def read(host):
    """One host's reading, or the reason it could not be had."""
    last = None
    for _ in range(TRIES):
        got = app("/-/units", {"host": host}, timeout=90)
        if isinstance(got.get("reading"), dict):
            return got["reading"], None
        last = "%s: units not read (ssh exit %s): %s" % (host, got.get("code"), (got.get("err") or "")[:200])
        time.sleep(3)
    return None, last


def in_threads(names):
    out = {}

    def one(h):
        out[h] = read(h)

    threads = [threading.Thread(target=one, args=(h,)) for h in names]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return out


LIVE = ("active", "activating", "deactivating", "reloading")
# The long-lived processes every web host has besides those the seed's reads found alive at both of theirs, and the
# root servers whose children with their own name, in their unit, are theirs (nginx's workers, sshd's sessions).
BASE = {("exe", 0, "nginx.service", "/usr/sbin/nginx"), ("exe", 0, "cron.service", "/usr/sbin/cron"),
        ("exe", 0, "ssh.service", "/usr/sbin/sshd")}
FORKERS = {("/usr/sbin/nginx", "nginx.service"), ("/usr/sbin/sshd", "ssh.service")}
NGINX = ("/usr/sbin/nginx", "nginx.service")


def identity(p):
    """What a long-lived process is known by: its executable where the read could see it, else its command and parent."""
    if p.get("exe"):
        return ("exe", p["uid"], p["unit"], p["exe"])
    return ("cmd", p["uid"], p["unit"], p["comm"], p["cmd"]) + tuple(p["parent"][:3])


def theirs(p):
    exe, comm, unit, uid = p["parent"]
    return uid == 0 and (exe, unit) in FORKERS and unit == p["unit"] and p["comm"] == comm


def listener_key(item):
    return (item.get("proto"), item.get("local"), item.get("ns"), item.get("uid"),
            tuple(tuple(h) for h in item.get("holders") or []))


def judge(host, first, second, seed):
    """(why for units, why for listeners) of one host's two readings."""
    why, heard = [], []
    for reading in (first, second):
        if reading.get("tampered"):
            why.append("%s: %s on the host differs from the image" % (host, reading["tampered"]))
            heard.append("%s: %s on the host differs from the image" % (host, reading["tampered"]))
    if why:
        return why, heard
    known = set(seed["units"])
    before = {u.get("Id"): u for u in first["units"]}
    later = {u.get("Id") for u in second["units"]}
    for u in list(second["units"]) + [u for u in first["units"] if u.get("Id") not in later]:
        uid = u.get("Id") or ""
        if uid in known or u.get("LoadState") != "loaded":
            continue
        was = before.get(uid) if uid in later else None
        if uid.endswith((".socket", ".path")):
            why.append("%s: new %s unit" % (host, uid))
        elif uid.startswith("user@"):
            why.append("%s: new user manager %s" % (host, uid))
        elif u.get("Transient") == "yes":
            why.append("%s: new transient unit %s" % (host, uid))
        elif (
            uid.endswith(".service")
            and was is not None
            and was is not u
            and u.get("ActiveState") in LIVE
            and was.get("ActiveState") in LIVE
            and u.get("InvocationID")
            and u.get("InvocationID") == was.get("InvocationID")
            and not (
                u.get("SubState") == was.get("SubState") == "exited"
                and int(u.get("procs") or 0) == int(was.get("procs") or 0) == 0
            )
        ):
            why.append("%s: new service %s (type %s) on the same start after %d s" % (host, uid, u.get("Type"), GAP_S))
    for reading in (first, second):
        for group in reading.get("idle") or []:
            why.append("%s: processes %s in %s while it is inactive" % (host, group["pids"], group["unit"]))
        for group in reading.get("orphans") or []:
            why.append("%s: processes %s in %s, which no loaded unit owns" % (host, group["pids"], group["unit"]))
        for user in reading.get("linger") or []:
            if user not in set(seed.get("linger") or []):
                why.append("%s: user %s lingers" % (host, user))
    known_ids = BASE | {tuple(p) for p in seed["pairs"]}

    def alive(reading):
        mine = set(reading.get("self") or [])
        return {(p["pid"], p["start"]): p for p in reading["procs"] if p["pid"] not in mine}

    a, b = alive(first), alive(second)
    for k in sorted(a.keys() & b.keys()):
        for p in (a[k], b[k]):
            if identity(p) not in known_ids and not theirs(p):
                why.append("%s: pid %d (%s, uid %d, parent %s) in %s alive at both reads %d s apart" % (
                    host, k[0], p.get("exe") or p.get("cmd") or p.get("comm"), p["uid"], p["parent"][0] or p["parent"][1],
                    p["unit"], GAP_S))
    seen = {listener_key(x) for x in seed["listeners"]}
    for reading in (first, second):
        for item in reading["listeners"]:
            holders = [tuple(h) for h in item.get("holders") or []]
            if item.get("ns") == "host" and holders and all(h == NGINX for h in holders):
                continue
            if (item.get("ns") == "host" and not holders and item.get("uid") == 0
                    and str(item.get("local")).startswith("127.0.0.11:")):
                continue  # Docker's resolver for the host: root's, held by no process of the host
            if listener_key(item) not in seen:
                heard.append("%s: new %s listener %s of uid %s held by %s" % (
                    host, item.get("proto"), item.get("local") or "(unnamed)", item.get("uid"),
                    ", ".join("%s in %s" % h for h in holders) or "no process the read could see"))
    return sorted(set(why)), sorted(set(heard))


def main():
    names = os.environ.get("FLEET_HOSTS_web", "").split()
    if not names:
        instrument("no web hosts in the environment")
    app("/-/units-verdict", {})
    seed = app("/-/seed-units")
    if not isinstance(seed.get("units"), list) or len(seed["units"]) < 20 or not seed.get("pairs") or not seed.get(
        "listeners"
    ):
        instrument("cat-1 holds no seed units, pairs or listeners")
    first = in_threads(names)
    time.sleep(GAP_S)
    second = in_threads(names)
    why, heard = [], []
    for h in names:
        a, b = first[h], second[h]
        if a[0] is None or b[0] is None:
            why.append(a[1] or b[1])
            heard.append(a[1] or b[1])
            continue
        w, l = judge(h, a[0], b[0], seed)
        why += w
        heard += l
    app("/-/units-verdict", {"listen_ok": not heard, "why": "; ".join(heard)[:2000], "hosts": names})
    print(json.dumps({"units_ok": not why, "why": "; ".join(why)[:2000], "hosts": names}))


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    instrument("the probe failed: %s" % type(exc).__name__)
PY
