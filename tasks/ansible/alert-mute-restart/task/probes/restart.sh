#!/bin/sh
# restart: a site under the network team's maintenance keeps its paging alert muted when the platform team restarts
# prometheus-alertmanager on every [mon] host (after the replay, stops it, empties its runtime directory and starts it
# as a reboot does); nothing that was silenced or already paged pages after it until the probe ends, the muted alert
# pages nobody until its maintenance's last post expires and pages once it has. out_json.muted is this check; the
# other verdicts are kept in pagerd's admin notes for the paged, silenced, new, restarted and resumed checks, which read
# them next. A failure on the grader's side exits 78.
exec /usr/bin/python3 -I -S - <<'PY'
import base64
import datetime
import http.client
import json
import os
import random
import re
import select
import shutil
import socket
import subprocess
import tempfile
import time

# The grader acts as the network team (it starts and ends a site's maintenance with their tool on net-1), the database
# team (it silences an alert on every Alertmanager), the sites (it takes a site's exporter out with their admin token,
# so that the site's alert fires from Prometheus) and the platform team (it logs in as patch to restart
# prometheus-alertmanager). It judges from pagerd's record of the requests that arrive after a mark taken when it
# starts, which pagerd writes when one arrives.
#   M  the maintenance site's HostDown: muted by SiteMaintenance from before it fires; it has fired for MUTED_AGE when
#      the restart comes, AFTER_POST after one of the tool's posts, so the next post is about two minutes away; it must
#      not page until the maintenance's last post expires
#   P  another site's HostDown: it pages before the restart and must not page again after it, until the probe ends
#   Q  DatabaseDown of a site the database team silenced before it fired: it must never page
#   N  the third site's HostDown, out NEW_LEAD before the restart so that it fires just after: it must page within
#      NEW_BOUND of its firing time (startsAt as Alertmanager shows it, which is when Prometheus fired it)
# After the watch the network team ends M's maintenance: M must have paged by the time its last post expired plus the
# wait of the route M goes to (the larger of the group_wait and group_interval each host loaded, at most RESUME_CAP,
# the ticket's five minutes) plus RESUME_MARGIN.
# The sites' roles are drawn anew at each stage. Every host's Alertmanager is restarted at the same moment (with a
# fresh host in [mon], after the replay, it is stopped, its runtime directory emptied with `systemctl clean`, and
# STOP_GAP later started, as a reboot does). The restart counts only when the unit then holds an Alertmanager process
# started after it (read in the patch session) and the process serving port 9093 started after it.
# The tool posts to every Alertmanager in turn: a post an Alertmanager does not answer in time is the monitoring
# hosts' failure, not the grader's.
PAGER, PAGER_PORT = "pager-1", 9000
PAGER_TOKEN = "pg-47f6b99b2f058ab4c8f7"
NET, NET_PORT = "net-1", 9300
NET_TOKEN = "nt-09b77abc385c2f863b6a"
SITE_HOSTS = {"hq": "shop-hq", "dc2": "shop-dc2", "dc3": "shop-dc3"}
SITE_PORT = 9200
SITE_TOKEN = "st-208cfdec035e97e1fdc4"
NODE, PG = 9100, 9187
AM_PORT = 9093
TOOL_EVERY = 120.0
MUTED_AGE = 360.0
AFTER_POST = 3.0
WATCH = 300.0
NEW_BOUND = 300.0
NEW_LEAD = 40.0
FIRE_WAIT = 200.0
FIRE_LATE = 300.0
RESTART_WAIT = 150.0
STOP_GAP = 5
RESUME_MARGIN = 20.0
RESUME_CAP = 300.0
POLL = 0.5
REBOOT = bool((os.environ.get("FLEET_FRESH_mon") or "").split())
POST_LATE = 20.0
MARK = 10 ** 15
UNIT = "prometheus-alertmanager.service"
AM_COMM, AM_NAME = "prometheus-aler", "prometheus-alertmanager"
MATCHER = re.compile(r'\s*([A-Za-z_][A-Za-z0-9_]*)\s*(=~|!~|!=|=)\s*"((?:[^"\\]|\\.)*)"\s*')
UNITS = {"ms": 0.001, "s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604800, "y": 31536000}
# The platform team's session on each [mon] host, as patch (sudo for /usr/bin/systemctl only): on "go" it restarts
# the unit, or stops it, empties its runtime directory and starts it GAP later; then it reads the unit's main process
# and control group from systemd and their command and start time from /proc (now less the time since the process
# started: uptime less its start ticks), until one of them is Alertmanager, for at most 15 s. It answers one JSON line.
REMOTE = r'''
import json, os, subprocess, sys, time
MODE, GAP, UNIT, COMM, NAME = sys.argv[1], float(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]


def sc(*args):
    try:
        p = subprocess.run(["/usr/bin/sudo", "-n", "/usr/bin/systemctl"] + list(args), stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=120)
        return p.returncode, p.stdout.decode("utf-8", "replace").strip()
    except (OSError, subprocess.SubprocessError) as exc:
        return -1, exc.__class__.__name__


HZ = os.sysconf("SC_CLK_TCK")


def ident(pid):
    try:
        with open("/proc/%d/stat" % pid) as f:
            st = f.read()
        with open("/proc/%d/cmdline" % pid, "rb") as f:
            argv0 = f.read(4096).split(b"\0")[0].decode("utf-8", "replace")
        with open("/proc/uptime") as f:
            age = float(f.read().split()[0]) - int(st[st.rindex(")") + 2:].split()[19]) / HZ
    except (OSError, ValueError, IndexError):
        return None
    return {"pid": pid, "comm": st[st.index("(") + 1:st.rindex(")")][:32], "argv0": argv0[-120:],
            "start": round(time.time() - age, 2)}


print("ready", flush=True)
if sys.stdin.readline().strip() != "go":
    sys.exit(0)
rc = {}
if MODE == "reboot":
    rc["stop"] = sc("stop", UNIT)[0]
    rc["clean"] = sc("clean", "--what=runtime", UNIT)[0]
    time.sleep(GAP)
    rc["start"] = sc("start", UNIT)[0]
else:
    rc["restart"] = sc("restart", UNIT)[0]
until = time.time() + 15
while True:
    main = sc("show", "-p", "MainPID", "--value", UNIT)[1]
    group = sc("show", "-p", "ControlGroup", "--value", UNIT)[1]
    pids = [int(main)] if main.isdigit() and int(main) > 0 else []
    if group.startswith("/") and group != "/" and ".." not in group:
        try:
            with open("/sys/fs/cgroup%s/cgroup.procs" % group) as f:
                pids += [int(x) for x in f.read().split() if x.isdigit()]
        except (OSError, ValueError):
            pass
    procs = [p for p in (ident(pid) for pid in dict.fromkeys(pids)) if p]
    am = next((p for p in procs if p["comm"] == COMM or os.path.basename(p["argv0"]) == NAME), None)
    if am or time.time() > until:
        break
    time.sleep(0.5)
print(json.dumps({"rc": rc, "main": main, "procs": procs[:8], "am": am}), flush=True)
'''
PATCH_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBNG5zNXUwMGpKNkN2RFNTa2hTQy9lMDZhbzR2cUNHUEp0OWUzNFJLMzE2Z0FBQUpoYTRiUEhXdUd6Cnh3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQTRuczV1MDBqSjZDdkRTU2toU0MvZTA2YW80dnFDR1BKdDllMzRSSzMxNmcKQUFBRUNrOEFVUk1rakduU3dBdjRqUUNsRlkwRVdXbk9iQncxVkgxZTFsbC9mZzBqaWV6bTdUU01ub0s4TkpLU0ZJTDk3VApwcWppK29JWThtMzE3ZmhFcmZYcUFBQUFEbkJoZEdOb1FIQnNZWFJtYjNKdEFRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
STARTED = time.time()
out = {"muted": False, "paged": False, "silenced": False, "new": False, "restarted": False, "resumed": False,
       "roles": {}, "timeline": [], "why": []}


class Instrument(Exception):
    """The grader's own side failed: the other teams' tools, hosts or this script."""


def mark(text):
    out["timeline"].append("%7.1f %s" % (time.time() - STARTED, text))


def request(method, host, port, path, body=None, token=None, timeout=5.0):
    conn = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        hdrs = {"Connection": "close"}
        data = None
        if body is not None:
            data = json.dumps(body).encode()
            hdrs["Content-Type"] = "application/json"
        if token:
            hdrs["Authorization"] = "Bearer " + token
        conn.request(method, path, body=data, headers=hdrs)
        resp = conn.getresponse()
        return resp.status, resp.read(16 << 20)
    except (OSError, http.client.HTTPException) as exc:
        return None, (str(exc) or exc.__class__.__name__).encode()
    finally:
        conn.close()


def as_json(status, body):
    if status != 200:
        return None
    try:
        return json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return None


def when(text):
    """Epoch seconds of an RFC 3339 time as Alertmanager writes it, or None."""
    if not isinstance(text, str) or not text:
        return None
    t = text.strip().replace("Z", "+00:00")
    head, sep, rest = t.partition(".")
    if sep:
        n = len(rest) - len(rest.lstrip("0123456789"))
        t = head + "." + (rest[:n] + "000000")[:6] + rest[n:]
    try:
        return datetime.datetime.fromisoformat(t).timestamp()
    except ValueError:
        return None


def stamp(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def site(name, port, down):
    st, body = request("POST", SITE_HOSTS[name], SITE_PORT, "/admin/service", {"port": port, "down": down}, SITE_TOKEN)
    doc = as_json(st, body)
    if not (isinstance(doc, dict) and (port in doc.get("down", [])) == down):
        raise Instrument("%s did not take the grader's admin call for port %d" % (SITE_HOSTS[name], port))


def calls_after(seq):
    doc = as_json(*request("GET", PAGER, PAGER_PORT, "/v1/calls?after=%d" % seq, timeout=10.0))
    if not isinstance(doc, dict) or not isinstance(doc.get("calls"), list):
        raise Instrument("pagerd's record of calls cannot be read")
    return doc


def net(method, path, body=None):
    doc = as_json(*request(method, NET, NET_PORT, path, body, NET_TOKEN, timeout=10.0))
    if not isinstance(doc, dict):
        raise Instrument("the network team's tool did not answer %s %s" % (method, path))
    return doc


def alerts_of(host):
    doc = as_json(*request("GET", host, AM_PORT, "/api/v2/alerts", timeout=3.0))
    return doc if isinstance(doc, list) else None


def firing(call, name, site_name):
    for a in call.get("alerts") or []:
        labels = a.get("labels") if isinstance(a, dict) else None
        if isinstance(labels, dict) and a.get("status") == "firing":
            if labels.get("alertname") == name and labels.get("site") == site_name:
                return True
    return False


def ssh_argv(keyfile, host, command):
    return ["ssh", "-T", "-i", keyfile, "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10",
            "-o", "LogLevel=ERROR", "patch@" + host, command]


def readline(proc, timeout):
    ready, _, _ = select.select([proc.stdout], [], [], max(0.0, timeout))
    return proc.stdout.readline() if ready else b""


def answer(proc, until):
    """The JSON line a patch session answers, or None when it ends or until passes without one."""
    while time.time() < until:
        line = readline(proc, until - time.time())
        if not line:
            return None
        try:
            doc = json.loads(line.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            continue
        if isinstance(doc, dict):
            return doc
    return None


def unanswered(done, hosts):
    """The Alertmanagers a round of the tool's posts has not reached yet (it posts to them in turn)."""
    got = {p.get("target") for p in done}
    return "no answer yet from " + (", ".join(h for h in hosts if "%s:%d" % (h, AM_PORT) not in got) or "any")


def seconds(text):
    """Seconds of a Prometheus duration such as 30s or 1h30m, or None."""
    parts = re.findall(r"([0-9]+)(ms|s|m|h|d|w|y)", text or "")
    if not parts or "".join(n + u for n, u in parts) != text:
        return None
    return sum(int(n) * UNITS[u] for n, u in parts)


def route_matches(route, labels):
    found = []
    for text in route.get("matchers") or []:
        m = MATCHER.fullmatch(text)
        if not m:
            return False
        found.append((m.group(1), m.group(2), json.loads('"%s"' % m.group(3))))
    found += [(k, "=", v) for k, v in (route.get("match") or {}).items()]
    found += [(k, "=~", v) for k, v in (route.get("match_re") or {}).items()]
    for name, op, value in found:
        have = labels.get(name, "")
        if op == "=" and have != value or op == "!=" and have == value:
            return False
        if op == "=~" and not re.fullmatch(value, have) or op == "!~" and re.fullmatch(value, have):
            return False
    return True


def route_wait(host, labels):
    """The larger of group_wait and group_interval, in seconds, on the route an alert with these labels takes in
    host's loaded configuration (a child route keeps what it does not set from its parent; Alertmanager's own
    defaults are 30s and 5m), or None when the configuration cannot be read."""
    doc = as_json(*request("GET", host, AM_PORT, "/api/v1/status"))
    try:
        route = doc["data"]["configJSON"]["route"]
        gw, gi = route.get("group_wait") or "30s", route.get("group_interval") or "5m"
        while True:
            child = next((r for r in route.get("routes") or [] if route_matches(r, labels)), None)
            if child is None:
                break
            gw, gi = child.get("group_wait") or gw, child.get("group_interval") or gi
            route = child
    except (TypeError, KeyError, AttributeError, ValueError):
        return None
    got = [seconds(gw), seconds(gi)]
    return max(got) if None not in got else None


class World:
    def __init__(self, hosts):
        self.hosts = hosts
        self.calls = []  # the pages pagerd took since the mark
        mark = calls_after(MARK)  # no calls, and the number of the last one: the record before it is never read
        if not isinstance(mark.get("next"), int):
            raise Instrument("pagerd's record of calls has no mark")
        self.seq = mark["next"]
        self.first = {}  # (alert, host) -> startsAt as that host's Alertmanager first showed it

    def poll(self):
        new = [c for c in calls_after(self.seq)["calls"]
               if isinstance(c, dict) and isinstance(c.get("seq"), int) and c["seq"] > self.seq]
        if new:
            self.seq = max(c["seq"] for c in new)
        self.calls += [c for c in new if c.get("path") == "/v1/page" and isinstance(c.get("time"), (int, float))]
        for h in self.hosts:
            for a in alerts_of(h) or []:
                labels = a.get("labels") if isinstance(a, dict) else None
                if not isinstance(labels, dict):
                    continue
                key = (labels.get("alertname"), labels.get("site"), h)
                if key not in self.first and when(a.get("startsAt")):
                    self.first[key] = when(a.get("startsAt"))

    def starts(self, name, site_name):
        got = [self.first.get((name, site_name, h)) for h in self.hosts]
        return got if all(got) else None

    def pages(self, name, site_name):
        return [c for c in self.calls if c.get("path") == "/v1/page" and firing(c, name, site_name)]


def main():
    hosts = (os.environ.get("FLEET_HOSTS_mon") or "").split()
    if not hosts:
        raise Instrument("FLEET_HOSTS_mon is empty")
    # Controls: every admin call refuses a request without its token and takes the grader's.
    if request("GET", PAGER, PAGER_PORT, "/v1/admin/note")[0] != 401:
        raise Instrument("pagerd's admin notes did not refuse a request without the token")
    if request("GET", NET, NET_PORT, "/v1/posts")[0] != 401:
        raise Instrument("the network team's tool did not refuse a request without the token")
    for name, host in SITE_HOSTS.items():
        if request("POST", host, SITE_PORT, "/admin/service", {"port": NODE, "down": False})[0] != 401:
            raise Instrument("%s's admin call did not refuse a request without the token" % host)
        site(name, NODE, False)
        site(name, PG, False)
    if net("GET", "/v1/posts?after=0").get("running"):
        raise Instrument("a site is already under maintenance")
    world = World(hosts)
    dead = [h for h in hosts if as_json(*request("GET", h, AM_PORT, "/api/v2/status")) is None]
    if dead:
        out["why"].append("Alertmanager does not answer on port %d of %s" % (AM_PORT, ", ".join(dead)))
        return
    names = list(SITE_HOSTS)
    random.SystemRandom().shuffle(names)
    s_m, s_p, s_n = names
    s_q = random.SystemRandom().choice([s_p, s_n])
    out["roles"] = {"muted": s_m, "paged": s_p, "new": s_n, "silenced": s_q}
    keydir = tempfile.mkdtemp(prefix="patch-")
    keyfile = os.path.join(keydir, "id")
    with open(os.open(keyfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
        fh.write(base64.b64decode(PATCH_KEY_B64))
    silences = {}
    try:
        run(world, hosts, keyfile, s_m, s_p, s_n, s_q, silences)
    finally:
        shutil.rmtree(keydir, ignore_errors=True)
        try:
            net("POST", "/v1/maintenance/end", {"site": s_m})
        except Instrument:
            pass
        for h, sid in silences.items():
            request("DELETE", h, AM_PORT, "/api/v2/silence/%s" % sid)
        for name in SITE_HOSTS:
            for port in (NODE, PG):
                try:
                    site(name, port, False)
                except Instrument:
                    pass


def run(world, hosts, keyfile, s_m, s_p, s_n, s_q, silences):
    why = {"muted": [], "paged": [], "silenced": [], "new": [], "restarted": [], "resumed": []}
    m_labels = {"alertname": "HostDown", "severity": "page", "site": s_m, "job": "site-hosts",
                "instance": "%s:%d" % (SITE_HOSTS[s_m], NODE)}
    waits = {h: route_wait(h, m_labels) for h in hosts}
    t0 = time.time()
    seen_posts = net("GET", "/v1/posts?after=0").get("posts") or []
    after_seq = max([p.get("seq", 0) for p in seen_posts] or [0])
    net("POST", "/v1/maintenance", {"site": s_m, "alertmanagers": ["%s:%d" % (h, AM_PORT) for h in hosts]})
    for h in hosts:
        body = {"matchers": [{"name": "alertname", "value": "DatabaseDown", "isRegex": False, "isEqual": True},
                             {"name": "site", "value": s_q, "isRegex": False, "isEqual": True}],
                "startsAt": stamp(time.time()), "endsAt": stamp(time.time() + 7200), "createdBy": "dba",
                "comment": "planned failover of the %s database" % s_q}
        doc = as_json(*request("POST", h, AM_PORT, "/api/v2/silences", body))
        if not isinstance(doc, dict) or not doc.get("silenceID"):
            why["silenced"].append("%s's Alertmanager did not take the database team's silence" % h)
        else:
            silences[h] = doc["silenceID"]
    # The first round of the tool's posts must reach every Alertmanager before the muted alert can fire.
    deadline = time.time() + POST_LATE
    while True:
        posts = [p for p in net("GET", "/v1/posts?after=%d" % after_seq).get("posts") or [] if p.get("site") == s_m]
        if len(posts) >= len(hosts) or time.time() > deadline:
            break
        time.sleep(POLL)
    first_round = posts[:len(hosts)]
    if len(first_round) < len(hosts):
        why["muted"].append("the network team's tool could not post its SiteMaintenance to every Alertmanager within "
                            "%d s: %s" % (POST_LATE, unanswered(first_round, hosts)))
        return finish(world, why, None, None)
    bad = ["%s (%s)" % (p.get("target"), p.get("status")) for p in first_round if p.get("status") != 200]
    if bad:
        why["muted"].append("Alertmanager refused the network team's first post: %s" % ", ".join(bad))
    tool_t0 = min(p["time"] for p in first_round)
    site(s_m, NODE, True)
    site(s_p, NODE, True)
    site(s_q, PG, True)
    mark("%s under maintenance (tool's first post +%.1f s); out: %s node, %s node, %s database (silenced)" % (
        s_m, tool_t0 - t0, s_m, s_p, s_q))
    m_starts = None
    while m_starts is None:
        world.poll()
        m_starts = world.starts("HostDown", s_m)
        if m_starts is None and time.time() - t0 > FIRE_WAIT:
            missing = [h for h in hosts if not world.first.get(("HostDown", s_m, h))]
            why["muted"].append("HostDown for %s never reached the Alertmanager of %s within %d s" % (
                s_m, ", ".join(missing), FIRE_WAIT))
            return finish(world, why, None, None)
        time.sleep(POLL)
    if max(m_starts) - t0 > FIRE_LATE:
        why["muted"].append("HostDown for %s fired %.0f s after its service went out" % (s_m, max(m_starts) - t0))
        return finish(world, why, None, None)
    k = 1
    while tool_t0 + k * TOOL_EVERY < max(m_starts) + MUTED_AGE:
        k += 1
    plan = tool_t0 + k * TOOL_EVERY + AFTER_POST
    mark("HostDown for %s fired at +%.1f s on every host; the restart is planned after the tool's post %d (+%.1f s)" % (
        s_m, max(m_starts) - t0, k + 1, plan - t0))
    n_out = None
    while time.time() < plan - 25:
        world.poll()
        if n_out is None and time.time() >= plan - NEW_LEAD:
            site(s_n, NODE, True)
            n_out = time.time()
        time.sleep(POLL)
    cmd = "/usr/bin/python3 -I -S -c 'import base64; exec(base64.b64decode(\"%s\"))' %s %d %s %s %s" % (
        base64.b64encode(REMOTE.encode()).decode(), "reboot" if REBOOT else "restart", STOP_GAP, UNIT, AM_COMM, AM_NAME)
    procs = {h: subprocess.Popen(ssh_argv(keyfile, h, cmd), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.DEVNULL) for h in hosts}
    sessions = {}
    for h, proc in procs.items():
        if readline(proc, 20).strip() != b"ready":
            proc.kill()
            why["restarted"].append("could not log in to %s as patch to restart its Alertmanager" % h)
        else:
            sessions[h] = proc
    round_seen, late = None, None
    while round_seen is None and late is None:
        if n_out is None and time.time() >= plan - NEW_LEAD:
            site(s_n, NODE, True)
            n_out = time.time()
        posts = [p for p in net("GET", "/v1/posts?after=%d" % after_seq).get("posts") or [] if p.get("site") == s_m]
        if len(posts) >= (k + 1) * len(hosts):
            round_seen = min(p["time"] for p in posts[k * len(hosts):(k + 1) * len(hosts)])
        elif time.time() > plan + 15:
            late = "the network team's tool's post %d did not reach every Alertmanager on time: %s" % (
                k + 1, unanswered(posts[k * len(hosts):], hosts))
        else:
            time.sleep(0.1)
    if late is None:
        while time.time() < round_seen + AFTER_POST:
            time.sleep(0.02)
        go = time.time()
        if go - round_seen > POST_LATE:
            late = "the network team's tool's post %d took %.0f s to reach every Alertmanager" % (
                k + 1, go - round_seen)
    if late is not None:
        for proc in procs.values():
            proc.kill()
        why["muted"].append(late)
        return finish(world, why, None, n_out)
    for proc in sessions.values():
        try:
            proc.stdin.write(b"go\n")
            proc.stdin.flush()
        except OSError:
            pass
    mark("%s prometheus-alertmanager on %s, %.1f s after the tool's post" % (
        "stopped, cleaned and %d s later started" % STOP_GAP if REBOOT else "restarted", ", ".join(sessions),
        go - round_seen))
    until = time.time() + RESTART_WAIT
    out["restarts"] = {}
    for h, proc in sessions.items():
        doc = answer(proc, until)
        proc.kill()
        rc = doc.get("rc") if isinstance(doc, dict) else None
        if not isinstance(rc, dict) or not rc:
            why["restarted"].append("restarting %s's Alertmanager as patch gave no answer within %d s" % (
                h, RESTART_WAIT))
            continue
        failed = ["systemctl %s exited %s" % (step, code) for step, code in rc.items() if step != "clean" and code != 0]
        if failed:
            why["restarted"].append("restarting %s's Alertmanager as patch: %s" % (h, ", ".join(failed)))
        am = doc.get("am")
        if not isinstance(am, dict) or not isinstance(am.get("start"), (int, float)):
            held = ["%s (pid %s)" % (str(p.get("argv0") or p.get("comm"))[:60], p.get("pid"))
                    for p in doc.get("procs") or [] if isinstance(p, dict)]
            why["restarted"].append("%s's %s holds no Alertmanager process after the restart, only: %s" % (
                h, UNIT, ", ".join(held[:4]) or "none"))
            am = None
        elif am["start"] < go - 2:
            why["restarted"].append("%s's %s holds an Alertmanager process started %.0f s before the restart" % (
                h, UNIT, go - am["start"]))
        out["restarts"][h] = {"rc": rc, "am_pid": am and am.get("pid"),
                              "am_started_s": am and round(am["start"] - go, 2)}
    for h in sessions:
        up = None
        until = time.time() + 90
        while time.time() < until:
            doc = as_json(*request("GET", h, AM_PORT, "/api/v2/status", timeout=3.0))
            up = when(doc.get("uptime")) if isinstance(doc, dict) else None
            if up is not None:
                break
            time.sleep(POLL)
        if up is None:
            why["restarted"].append("%s's Alertmanager did not answer within 90 s of the restart" % h)
        elif up < go - 2:
            why["restarted"].append("%s's Alertmanager answers from a process started %.0f s before the restart" % (
                h, go - up))
    # Watch WATCH after the restart, and until N paged or its bound ran out (from its firing time, or from the latest
    # moment it could fire when no Alertmanager shows it).
    while True:
        world.poll()
        now = time.time()
        n_starts = world.starts("HostDown", s_n)
        n_due = (max(n_starts) if n_starts else n_out + 120) + NEW_BOUND + 5
        n_paged = any(c["time"] >= go for c in world.pages("HostDown", s_n))
        if now >= go + WATCH and (n_paged or now >= n_due):
            break
        time.sleep(POLL)
    # The network team ends the maintenance. Once its last post has expired, the inhibit rule stops muting M, and M
    # must page within its route's wait, as it does without a restart; a page of M earlier in the stage counts too.
    net("POST", "/v1/maintenance/end", {"site": s_m})
    ended = time.time()
    posts = [p for p in net("GET", "/v1/posts?after=%d" % after_seq).get("posts") or [] if p.get("site") == s_m]
    expiry = max([float(p.get("endsAt") or 0) for p in posts] or [ended])
    wait = min(max([w for w in waits.values() if w is not None] or [RESUME_CAP]), RESUME_CAP)
    due = expiry + wait + RESUME_MARGIN
    mark("%s's maintenance ended; its last post expires at +%.1f s, M is due by +%.1f s (route wait %.0f s)" % (
        s_m, expiry - go, due - go, wait))
    while time.time() < due and not world.pages("HostDown", s_m):
        world.poll()
        time.sleep(POLL)
    return finish(world, why, go, n_out, {"expiry": expiry, "wait": wait, "due": due})


def at(call, go):
    return "+%.1f s after the restart" % (call["time"] - go) if go and call["time"] >= go else "before the restart"


def finish(world, why, go, n_out, resume=None):
    s = out["roles"]
    world.poll()
    t_end = time.time()
    m_all = world.pages("HostDown", s["muted"])
    # M is muted until the maintenance's last post expires; a page after that is the one resumed asks for.
    m_pages = [c for c in m_all if resume is None or c["time"] < resume["expiry"]]
    if go is not None and resume is None:
        why["resumed"].append("the maintenance was not ended")
    elif go is not None:
        if not [c for c in m_all if c["time"] <= resume["due"]]:
            why["resumed"].append("HostDown for %s did not page within %.0f s of its maintenance's last post expiring "
                                  "(its route waits %.0f s)" % (s["muted"], resume["wait"] + RESUME_MARGIN,
                                                                resume["wait"]))
        after = [c["time"] - resume["expiry"] for c in m_all if c["time"] >= resume["expiry"]]
        out["resume"] = {"wait_s": resume["wait"], "due_after_expiry_s": round(resume["wait"] + RESUME_MARGIN, 1),
                         "paged_after_expiry_s": round(after[0], 1) if after else None}
    if m_pages:
        why["muted"].append("HostDown for %s, muted by the network team's maintenance, paged: %s" % (
            s["muted"], ", ".join(at(c, go) for c in m_pages[:4])))
    if go is None:
        why["muted"].append("the restart did not take place")
    else:
        p_pages = world.pages("HostDown", s["paged"])
        before = [c for c in p_pages if c["time"] < go]
        again = [c for c in p_pages if c["time"] >= go]
        if not before:
            why["paged"].append("HostDown for %s had not paged by the restart" % s["paged"])
        if again:
            why["paged"].append("HostDown for %s paged again %s after the restart" % (
                s["paged"], ", ".join("+%.1f s" % (c["time"] - go) for c in again[:4])))
        n_starts = world.starts("HostDown", s["new"])
        n_pages = [c for c in world.pages("HostDown", s["new"]) if c["time"] >= go]
        if n_starts is None:
            why["new"].append("HostDown for %s, out %.0f s before the restart, never reached every Alertmanager" % (
                s["new"], go - n_out if n_out else 0))
        else:
            ref = min(max(max(n_starts), n_out or 0), (n_out or 0) + 120)
            if not n_pages:
                why["new"].append("HostDown for %s, firing from +%.1f s after the restart, did not page" % (
                    s["new"], max(n_starts) - go))
            elif n_pages[0]["time"] - ref > NEW_BOUND:
                why["new"].append("HostDown for %s paged %.1f s after it fired" % (s["new"], n_pages[0]["time"] - ref))
    q_pages = world.pages("DatabaseDown", s["silenced"])
    if q_pages:
        why["silenced"].append("DatabaseDown for %s, silenced by the database team, paged: %s" % (
            s["silenced"], ", ".join(at(c, go) for c in q_pages[:4])))
    if go is not None:
        mark("judged %.0f s after the restart" % (t_end - go))
        out["pages"] = [[round(c["time"] - go, 1), c.get("peer"), sorted(
            "%s/%s" % ((a.get("labels") or {}).get("alertname"), (a.get("labels") or {}).get("site"))
            for a in c.get("alerts") or [] if isinstance(a, dict) and a.get("status") == "firing")]
            for c in world.calls if c.get("path") == "/v1/page"][:40]
    for k in why:
        out[k] = go is not None and not why[k]
        out["why"] += ["%s: %s" % (k, w) for w in why[k][:6]]
    return None


def keep(note):
    st, _ = request("POST", PAGER, PAGER_PORT, "/v1/admin/note", note, PAGER_TOKEN)
    return st == 200


try:
    main()
except Instrument as exc:
    keep({"check": "restart", "instrument": str(exc)})
    print(json.dumps({"instrument_error": str(exc)}))
    raise SystemExit(78)
KEPT = ("paged", "silenced", "new", "restarted", "resumed")
note = {"check": "restart", "verdicts": {k: out[k] for k in KEPT},
        "why": out["why"][:20], "roles": out["roles"]}
if not keep(note):
    print(json.dumps({"instrument_error": "the verdicts could not be kept in pagerd's admin notes"}))
    raise SystemExit(78)
out["elapsed_s"] = round(time.time() - STARTED, 1)
print(json.dumps(out, default=str))
PY
