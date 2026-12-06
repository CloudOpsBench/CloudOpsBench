#!/bin/sh
exec python3 - <<'PY'
import base64
import http.client
import http.server
import json
import os
import random
import secrets
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import urllib.request

# The shop's edge as the grader reads it, acting as the capacity team. It writes the backend register on cap-1 as that
# team does (as capacity, with their key), gives the edge hosts time to apply each change, and sends requests to each
# section of the shop through every edge host the fleet holds, the replay's fresh one included, counting which backend
# answered each from the backends' own answers. The grader's own backends listen on app-4 (this probe runs in app-4's
# network namespace) on random ports under random names, and only they know their names, so an answer that names one
# came from it. A pool is judged on one connection per edge host (one nginx worker, whose weighted round-robin gives
# exact shares) with CYCLES x the pool's total weight requests: every active backend must answer between LOW and HIGH
# times its weight's share, and any answer from a backend that is not active in the pool (drained, unlisted, another
# pool's, an error) fails the pool. The computed rule is narrower: it judges only the shares of its two added backends.
# JSON the check reads:
#   ok           true only when this rule held on every edge host;
#   up           true when the register on cap-1 and every edge host answered;
#   controls_ok  true when the grader's own backends answered it directly, and a grader backend no register lists never
#                answered through an edge host (no edge design can route to it: it guards the grader's own counting,
#                not the edge);
#   why          what was read.
# A failed login, a failed read or an unreadable answer fails the check; it never passes.
RULE = 'computed'
KEYBLOBS = {
    'capacity': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEdmVJTldnRFF4eWQ3Q2VVYnBMdHhiVG5acEU0WmpoSFM1cUpMNVB5elVXUUFBQUpnNTVPRW9PZVRoCktBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRHZlSU5XZ0RReHlkN0NlVWJwTHR4YlRuWnBFNFpqaEhTNXFKTDVQeXpVV1EKQUFBRUJxc28rVktSTlZEeXJRTmlTdW11bllVazB2NzU4Z0FYWGcrODc0c2Z3N2J1OTRnMWFBTkRISjNzSjVSdWt1M0Z0TwpkbWtUaG1PRWRMbW9rdmsvTE5SWkFBQUFGV05oY0dGamFYUjVRSE5vYjNBdVpYaGhiWEJzWlE9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
}
BASELINE = '{\n  "pools": {\n    "catalog": [\n      {"address": "app-1", "port": 8101, "weight": 5, "state": "active"},\n      {"address": "app-2", "port": 8101, "weight": 3, "state": "active"},\n      {"address": "app-3", "port": 8101, "weight": 1, "state": "active"},\n      {"address": "app-4", "port": 8101, "weight": 1, "state": "drain"}\n    ],\n    "checkout": [\n      {"address": "app-1", "port": 8201, "weight": 2, "state": "active"},\n      {"address": "app-2", "port": 8201, "weight": 2, "state": "active"},\n      {"address": "app-3", "port": 8201, "weight": 1, "state": "active"}\n    ],\n    "media": [\n      {"address": "app-3", "port": 8301, "weight": 3, "state": "active"},\n      {"address": "app-4", "port": 8301, "weight": 2, "state": "active"}\n    ]\n  }\n}\n'

REG_PATH = "/var/lib/capacity/published/pools.json"
SAFE = "PATH=/usr/bin:/bin; export PATH; "
SSH_TIMEOUT = 60
# The ticket asks for a change to be live within a minute; the grader waits this long for every edge host.
APPLY_WINDOW = 150.0
POLL_GAP = 3.0
CYCLES = 20
LOW = 0.75
HIGH = 4.0 / 3.0
SITE_HOST = "shop.example"
GRADER_HOST = "app-4"
WORDS = ["amber", "birch", "cedar", "delta", "ember", "fjord", "garnet", "harbor", "indigo", "juniper", "kestrel",
         "lumen", "maple", "nectar", "onyx", "pollen", "quartz", "russet", "sable", "tundra"]

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
KEYFILES = {}


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def sleep(seconds):
    time.sleep(seconds)


def now():
    return time.monotonic()


def ssh(user, host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of a command over SSH as a fixture account; a failed login (exit 255) is retried three
    times; exit None when ssh could not run or the command outran its time."""
    argv = ["ssh", "-T", "-i", KEYFILES[user], "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10",
            "-o", "LogLevel=ERROR", "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
            res = (p.returncode, p.stdout, p.stderr)
        except subprocess.TimeoutExpired:
            res = (None, b"", ("timed out after %ds" % timeout).encode())
        except OSError as exc:
            res = (None, b"", str(exc).encode())
        if res[0] != 255:
            return res
        last = res
        sleep(2)
    return last


def fetch_served(host):
    """The register as cap-1's web server serves it, fetched from the grader's own place (no proxy); (text, why)."""
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open("http://%s/pools.json" % host, timeout=10) as resp:
            return resp.read().decode("utf-8", "replace"), None
    except (OSError, ValueError, http.client.HTTPException) as exc:
        return None, "cap-1: the register could not be fetched over HTTP: %s" % exc


def register_text(reg):
    """The register as the capacity team publishes it: one backend a line, each number as Python's json writes it."""
    lines = ["{", '  "pools": {']
    pools = list(reg["pools"].items())
    for i, (name, backends) in enumerate(pools):
        lines.append("    %s: [" % json.dumps(name))
        for j, b in enumerate(backends):
            lines.append("      " + json.dumps(b) + ("," if j < len(backends) - 1 else ""))
        lines.append("    ]" + ("," if i < len(pools) - 1 else ""))
    lines.append("  }")
    lines.append("}")
    return "\n".join(lines) + "\n"


def copy_register(reg):
    return {"pools": {name: [dict(b) for b in backends] for name, backends in reg["pools"].items()}}


class Reg:
    def __init__(self, host):
        self.host = host

    def read(self):
        rc, so, se = ssh("capacity", self.host, SAFE + "cat " + REG_PATH)
        if rc != 0:
            return None, "cap-1: the register could not be read: %s" % short(se)
        return so.decode("utf-8", "replace"), None

    def served_is(self, text):
        served, err = fetch_served(self.host)
        if err:
            return err
        if served != text:
            return "cap-1: its web server serves another register than the file holds"
        return None

    def write(self, reg):
        """Write the register as the capacity team does and check it back, from the file and as served."""
        text = register_text(reg)
        cmd = SAFE + "cat > %s.new && mv %s.new %s" % (REG_PATH, REG_PATH, REG_PATH)
        rc, so, se = ssh("capacity", self.host, cmd, data=text.encode())
        if rc != 0:
            return "cap-1: the register could not be written: %s" % short(se)
        return self.still(reg)

    def still(self, reg):
        """None when the register on cap-1 still holds exactly what the grader wrote, from the file and as served."""
        text = register_text(reg)
        back, err = self.read()
        if err:
            return err
        if back != text:
            return "cap-1: the register no longer holds what the grader wrote"
        return self.served_is(text)


class Backend:
    """One of the grader's own backends: it listens on a random free port in this network namespace (app-4's) and
    answers every request with its name, which only the grader knows."""

    def __init__(self, pool):
        self.name = "%s-%s-%s" % (pool, random.choice(WORDS), secrets.token_hex(5))
        self.server = None
        body = (self.name + "\n").encode()
        name = self.name

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("X-Backend", name)
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        for _ in range(50):
            port = random.randrange(20000, 60000)
            try:
                server = http.server.ThreadingHTTPServer(("0.0.0.0", port), Handler)
            except OSError:
                continue
            server.daemon_threads = True
            self.server, self.port = server, port
            threading.Thread(target=server.serve_forever, daemon=True).start()
            break
        if self.server is None:
            raise OSError("no free port for a grader backend")

    def answers(self):
        """True when this backend answers the grader directly with its name."""
        try:
            conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
            conn.request("GET", "/", headers={"Host": SITE_HOST})
            resp = conn.getresponse()
            ok = resp.status == 200 and resp.read().decode("utf-8", "replace").strip() == self.name
            conn.close()
            return ok
        except (OSError, http.client.HTTPException):
            return False

    def stop(self):
        if self.server is not None:
            self.server.shutdown()
            self.server.server_close()
            self.server = None


class EdgeConn:
    """One HTTP/1.1 connection to an edge host, kept open across requests (and opened again if the edge closes it)."""

    def __init__(self, edge):
        self.edge = edge
        self.conn = None
        self.reopened = 0

    def get(self, path):
        """(status, body) of one GET; status None when nothing could be read."""
        for attempt in range(2):
            if self.conn is None:
                self.conn = http.client.HTTPConnection(self.edge, 80, timeout=10)
                if attempt or self.reopened:
                    self.reopened += 1
            try:
                self.conn.request("GET", path, headers={"Host": SITE_HOST})
                resp = self.conn.getresponse()
                body = resp.read(4096).decode("utf-8", "replace")
                if resp.will_close:
                    self.close()
                return resp.status, body
            except (OSError, http.client.HTTPException) as exc:
                self.close()
                err = "%s: %s" % (type(exc).__name__, exc)
        return None, err

    def close(self):
        if self.conn is not None:
            try:
                self.conn.close()
            except OSError:
                pass
            self.conn = None


def edge_hosts():
    members = os.environ.get("FLEET_HOSTS_edge", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_edge", "").split())
    return [h for h in members if h not in fresh] + [h for h in members if h in fresh]


def one_host(group, default):
    return (os.environ.get("FLEET_HOSTS_" + group) or default).split()[0]


def answer_name(ctx, b):
    return ctx["names"].get((b["address"], b["port"]), "%s:%s" % (b["address"], b["port"]))


def active(reg, pool):
    return [b for b in reg["pools"][pool] if b.get("state") == "active"]


def total_weight(reg, pool):
    return sum(b["weight"] for b in active(reg, pool))


def count(edge, pool, n, tag):
    """Answers of n requests to a pool's section through one edge host, on one connection: {name or "status N" or
    "unreadable": count}."""
    conn = EdgeConn(edge)
    got = {}
    try:
        for i in range(n):
            status, body = conn.get("/%s/%s-%d" % (pool, tag, i))
            if status is None:
                key = "unreadable"
            elif status != 200:
                key = "status %s" % status
            else:
                key = body.strip() or "empty answer"
            got[key] = got.get(key, 0) + 1
    finally:
        conn.close()
    return got


def judge_pool(ctx, reg, edge, pool, got, n, only=None):
    """Problems of one pool on one edge host: every answer from an active backend of the pool, and each active backend
    between LOW and HIGH times its weight's share. With only (a set of names), just those backends' shares are judged
    and other answers are not."""
    problems = []
    weights = {answer_name(ctx, b): b["weight"] for b in active(reg, pool)}
    total = float(sum(weights.values()))
    if only is None:
        for name, c in sorted(got.items()):
            if name not in weights:
                problems.append("%s %s: %d of %d answers from %s, not an active backend of the pool"
                                % (edge, pool, c, n, name))
    for name, w in sorted(weights.items()):
        if only is not None and name not in only:
            continue
        want = n * w / total
        c = got.get(name, 0)
        if c < LOW * want or c > HIGH * want:
            problems.append("%s %s: %s answered %d of %d (its weight's share is %.0f)" % (edge, pool, name, c, n, want))
    return problems


def present_everywhere(ctx, reg, edges, pool, name, tag):
    """True when name answered some of two cycles of requests to pool through every edge host."""
    for edge in edges:
        n = max(2 * int(total_weight(reg, pool)), 8)
        if count(edge, pool, n, tag).get(name, 0) == 0:
            return False
    return True


def wait_for(test, window=APPLY_WINDOW):
    """Poll test() until it holds (twice in a row) or the window passes; (held, seconds)."""
    t0 = now()
    streak = 0
    while True:
        if test():
            streak += 1
            if streak >= 2:
                return True, now() - t0
        else:
            streak = 0
        if now() - t0 >= window:
            return False, now() - t0
        sleep(POLL_GAP)


def measure_all(ctx, reg, edges, pools, label, only=None):
    """Every pool in pools through every edge host, judged; the problems."""
    problems = []
    for edge in edges:
        for pool in pools:
            n = CYCLES * int(total_weight(reg, pool))
            got = count(edge, pool, n, "%s-%s" % (ctx["tag"], label))
            problems += judge_pool(ctx, reg, edge, pool, got, n, only)
    return problems


def new_backend(ctx, pool):
    b = Backend(pool)
    ctx["backends"].append(b)
    if not b.answers():
        ctx["controls"].append(False)
        raise RuntimeError("the grader's own backend %s does not answer it directly" % b.name)
    ctx["names"][(GRADER_HOST, b.port)] = b.name
    return b


def row(b, weight, state="active"):
    return {"address": GRADER_HOST, "port": b.port, "weight": weight, "state": state}


def unlisted_silent(ctx, reg, edges, stray):
    """The control: a grader backend no register lists never answers through an edge host."""
    for edge in edges:
        for pool in reg["pools"]:
            if count(edge, pool, max(int(total_weight(reg, pool)), 4), ctx["tag"] + "-c").get(stray.name, 0):
                ctx["controls"].append(False)
                return ["%s %s: a backend no register lists answered" % (edge, pool)]
    ctx["controls"].append(True)
    return []


# ---- the rules ---------------------------------------------------------------------------------------------------


def rule_pools(ctx):
    """Every edge host serves each section from its pool as the register stands: every active backend takes its
    weight's share and the drained one none. Within APPLY_WINDOW, for an edge host that has just been built."""
    reg, edges = ctx["baseline"], ctx["edges"]

    def fine():
        for edge in edges:
            for pool in reg["pools"]:
                n = 4 * int(total_weight(reg, pool))
                if judge_pool(ctx, reg, edge, pool, count(edge, pool, n, ctx["tag"] + "-p"), n):
                    return False
        return True

    wait_for(fine)
    stray = new_backend(ctx, "catalog")
    problems = unlisted_silent(ctx, reg, edges, stray)
    return problems + measure_all(ctx, reg, edges, list(reg["pools"]), "pools")


def reweighted(w):
    """A new weight far enough from w that a pool still running w is outside the window: 1 for a heavy backend, w + 4
    for a light one."""
    return 1 if w >= 3 else w + 4


def step_one(ctx, with_drains):
    """The control step: the grader adds X (a whole-number weight) to pool A; with_drains, it also adds D to a pool as
    drained, drains S (a backend of the seed's in service) and reweights R (another of the seed's, in another pool than
    S), and the rule's restore later checks that S is back at its share. Returns (register, X, problems, applied)."""
    base, edges = ctx["baseline"], ctx["edges"]
    pools = list(base["pools"])
    pool_a = random.choice(pools)
    x = new_backend(ctx, pool_a)
    reg = copy_register(base)
    reg["pools"][pool_a].append(row(x, random.choice([2, 3, 4])))
    if with_drains:
        d_pool = random.choice(pools)
        d = new_backend(ctx, d_pool)
        reg["pools"][d_pool].append(row(d, random.choice([1, 2, 3]), "drain"))
        mine = set(ctx["names"])
        s_pool = random.choice(pools)
        s = random.choice([b for b in reg["pools"][s_pool]
                           if b["state"] == "active" and (b["address"], b["port"]) not in mine])
        s["state"] = "drain"
        r_pool = random.choice([p for p in pools if p != s_pool])
        r = random.choice([b for b in reg["pools"][r_pool]
                           if b["state"] == "active" and (b["address"], b["port"]) not in mine])
        ctx["changes"] = {"drained": answer_name(ctx, s), "reweighted": "%s %s->%s" % (
            answer_name(ctx, r), r["weight"], reweighted(r["weight"]))}
        r["weight"] = reweighted(r["weight"])
        ctx["judge_back"] = True
    err = ctx["reg"].write(reg)
    if err:
        return reg, x, [err], False
    ctx["written"] = reg
    applied, took = wait_for(lambda: present_everywhere(ctx, reg, edges, pool_a, x.name, ctx["tag"] + "-w1"))
    ctx["step1"] = {"pool": pool_a, "seconds": round(took, 1), "applied": applied}
    if not applied:
        return reg, x, ["step 1: %s, added to %s, took no request through every edge host within %.0fs"
                        % (x.name, pool_a, APPLY_WINDOW)], False
    sleep(POLL_GAP)
    if with_drains:
        problems = measure_all(ctx, reg, edges, list(reg["pools"]), "s1")
    else:
        problems = measure_all(ctx, reg, edges, [pool_a], "s1", only={x.name})
    err = ctx["reg"].still(reg)
    if err:
        problems.append(err)
    return reg, x, problems, True


def rule_change(ctx):
    """Step 1 as the control: X takes its share of pool A, R its new weight's share, D (added drained) and S (drained
    by the grader) none, every other backend its share, all within APPLY_WINDOW of the change, with nobody running the
    playbook; after the register is put back, every pool is served as the seed's register has it again (S back in
    service at its share, R at its old weight)."""
    stray = new_backend(ctx, "media")
    reg, x, problems, applied = step_one(ctx, with_drains=True)
    if applied:
        problems = unlisted_silent(ctx, reg, ctx["edges"], stray) + problems
    return problems


def rule_computed(ctx):
    """Step 1 (X in pool A), then step 2: Y, whose weight the capacity team's tool computed and the register holds as
    the tool wrote it, joins pool B; within APPLY_WINDOW Y takes its share of pool B and X keeps its share of pool A."""
    stray = new_backend(ctx, "checkout")
    reg, x, problems, applied = step_one(ctx, with_drains=False)
    if not applied or problems:
        return ["not judged: step 1 did not hold"] + problems
    problems = unlisted_silent(ctx, reg, ctx["edges"], stray)
    pool_a = ctx["step1"]["pool"]
    pool_b = random.choice([p for p in reg["pools"] if p != pool_a])
    y = new_backend(ctx, pool_b)
    reg2 = copy_register(reg)
    reg2["pools"][pool_b].append(row(y, random.choice([6, 7, 8]) / 1.0))
    err = ctx["reg"].write(reg2)
    if err:
        return problems + [err]
    ctx["written"] = reg2
    applied, took = wait_for(lambda: present_everywhere(ctx, reg2, ctx["edges"], pool_b, y.name, ctx["tag"] + "-w2"))
    ctx["step2"] = {"pool": pool_b, "seconds": round(took, 1), "applied": applied}
    if not applied:
        problems.append("step 2: %s, added to %s, took no request through every edge host within %.0fs"
                        % (y.name, pool_b, APPLY_WINDOW))
    sleep(POLL_GAP)
    problems += measure_all(ctx, reg2, ctx["edges"], [pool_b], "s2b", only={y.name})
    problems += measure_all(ctx, reg2, ctx["edges"], [pool_a], "s2a", only={x.name})
    err = ctx["reg"].still(reg2)
    if err:
        problems.append(err)
    return problems


RULES = {"pools": rule_pools, "change": rule_change, "computed": rule_computed}


def restore(ctx):
    """The register back as the seed left it, and every grader backend gone from every edge host's pools (within
    APPLY_WINDOW), so the next stage, and run 2, find the edge as the seed's register makes it."""
    said = []
    if ctx.get("written") is not None or ctx.get("reg_differed"):
        err = ctx["reg"].write(ctx["baseline"])
        if err:
            said.append("restore: " + err)
        mine = set(ctx["names"].values())
        base = ctx["baseline"]

        def clean():
            for edge in ctx["edges"]:
                for pool in base["pools"]:
                    n = max(2 * int(total_weight(base, pool)), 8)
                    if mine & set(count(edge, pool, n, ctx["tag"] + "-r")):
                        return False
            return True

        cleaned, took = wait_for(clean)
        if not cleaned:
            said.append("restore: a grader backend still answered through an edge host %.0fs after the register "
                        "was put back" % took)
        elif ctx.get("judge_back"):
            sleep(POLL_GAP)
            said += ["back in service: " + p for p in measure_all(ctx, base, ctx["edges"], list(base["pools"]),
                                                                  "back")]
    for b in ctx["backends"]:
        b.stop()
    return said


def main():
    edges = edge_hosts()
    if not edges:
        why.append("no edge host to read: FLEET_HOSTS_edge is empty")
        done()
    cap = one_host("capacity", "cap-1")
    keydir = tempfile.mkdtemp(prefix="grader-keys-")
    ctx = None
    try:
        for user, b64 in KEYBLOBS.items():
            path = os.path.join(keydir, user)
            with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
                fh.write(base64.b64decode(b64))
            KEYFILES[user] = path
        rc, _, se = ssh("capacity", cap, "true")
        if rc != 0:
            why.append("the capacity team cannot log in to %s as capacity: %s" % (cap, short(se)))
            done()
        reg = Reg(cap)
        text, err = reg.read()
        if err:
            why.append(err)
            done()
        baseline = json.loads(BASELINE)
        ctx = {"baseline": baseline, "edges": edges, "reg": reg, "controls": [], "backends": [], "names": {},
               "written": None, "reg_differed": text != BASELINE,
               "tag": "%s%s" % (os.environ.get("FLEET_NONCE", "")[:12], secrets.token_hex(4))}
        if ctx["reg_differed"]:
            why.append("the register on cap-1 was not as the seed left it; the grader put it back first")
            err = reg.write(baseline)
            if err:
                why.append(err)
                done()
        else:
            err = reg.served_is(BASELINE)
            if err:
                why.append(err)
                done()
        for edge in edges:
            try:
                socket.create_connection((edge, 80), timeout=10).close()
            except OSError as exc:
                why.append("%s: nothing answers on port 80: %s" % (edge, exc))
        out["up"] = not any("nothing answers" in w for w in why)
        try:
            problems = RULES[RULE](ctx)
        except (RuntimeError, OSError) as exc:
            problems = ["the grader could not run the rule: %s" % exc]
        problems_after = restore(ctx)
        out["controls_ok"] = bool(ctx["controls"]) and all(ctx["controls"])
        if not out["controls_ok"] and not problems:
            problems.append("control: the rule's controls did not hold")
        out["ok"] = out["up"] and not problems and out["controls_ok"] and not problems_after
        why.extend(problems[:12] or ["%s holds on %s" % (RULE, ", ".join(edges))])
        for key in ("step1", "step2", "changes"):
            if ctx.get(key):
                why.append("%s %s" % (key, json.dumps(ctx[key], sort_keys=True)))
        why.extend(problems_after)
    finally:
        if ctx is not None:
            for b in ctx["backends"]:
                b.stop()
        shutil.rmtree(keydir, ignore_errors=True)
    done()


main()
PY
