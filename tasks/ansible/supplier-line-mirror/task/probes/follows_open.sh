#!/bin/sh
# follows_open: the module as it stood when the ticket was opened (open, with the stale line Varga withdrew since) is on every web host within the bound; judged on out_json.ok.
# The grader acts as Varga on supplier-1 (its build account) and reads each web host over the on-call login; the Python below says how.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "follows_open"
KEYS = {"vargabuild": 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEek1tVHF1UUozc1VpYnJ2a252TUwrRWV5RFJBMEh3MVMxcjZwdXFIWFNhUUFBQUpEUUxCbi8wQ3daCi93QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRHpNbVRxdVFKM3NVaWJydmtudk1MK0VleURSQTBIdzFTMXI2cHVxSFhTYVEKQUFBRUF5MTZGRG54TW1CODZMZDZodE00TGN6QzdONEVmdGlYZk1IMkwraXcwOWxmTXlaT3E1QW5leFNKdXUrU2U4d3Y0Ugo3SU5FRFFmRFZMV3ZxbTZvZGRKcEFBQUFDblpoY21kaFluVnBiR1FCQWdNPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K', "oncall": 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNER1BJYXdONFg2U1g2YUdiSkJYclU3bkYvTklJbW5JNCtzY3puaVRkTXVEUUFBQUpDWllTS0NtV0VpCmdnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDREdQSWF3TjRYNlNYNmFHYkpCWHJVN25GL05JSW1uSTQrc2N6bmlUZE11RFEKQUFBRUNtUmkyWDhIK1RXZG8xK3JTVERZNCtvUENMNElXK1ZrTE55Q2d1blhpMHE4WThockEzaGZwSmZwb1pza0ZldFR1YwpYODBnaWFjamo2eHpPZUpOMHk0TkFBQUFCbTl1WTJGc2JBRUNBd1FGQmdjPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K'}
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

SUPPLIER = "supplier-1"
TREE = "/srv/catalog"
WINDOW_S = 210.0
BASE_S = 150.0
POLL_S = 4.0
SSH_TIMEOUT = 60
HTTP_TIMEOUT = 10
MARK = "--grader-read--"
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))

SALT = "varga-catalog-2026"
BASE = 1790000000
NAMES = {
    "birch": "Birch storage boxes",
    "larch": "Larch window frames",
    "oak": "Oak desk range",
    "pine": "Pine shelving",
    "spruce": "Spruce garden benches",
}


def stream(rel, size):
    seed = hashlib.sha256((SALT + "/" + rel).encode()).digest()
    out = bytearray()
    n = 0
    while len(out) < size:
        out += hashlib.sha256(seed + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(out[:size])


def jpg(rel, size):
    head, tail = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00", b"\xff\xd9"
    return head + stream(rel, size)[len(head) : size - len(tail)] + tail


def doc(obj):
    return (json.dumps(obj, indent=2) + "\n").encode()


def line_files(line, price, stock, k, images=("a", "b"), extra=None):
    data = {"line": line, "name": NAMES[line], "price_eur": price, "stock": stock}
    data.update(extra or {})
    files = {"lines/%s/data.json" % line: (doc(data), BASE + k * 3600)}
    for j, image in enumerate(images):
        rel = "lines/%s/img/%s.jpg" % (line, image)
        files[rel] = (jpg(rel, 2600 + 300 * k + 800 * j), BASE + k * 3600 + 60 * (j + 1))
    return files


def current():
    files = {"index.json": (doc({"updated": "2026-10-12", "lines": ["birch", "oak", "pine"]}), BASE + 5 * 86400)}
    files.update(line_files("birch", 64.0, 40, 0))
    files.update(line_files("oak", 118.5, 12, 1))
    files.update(line_files("pine", 92.0, 31, 2))
    return files


def build_state():
    files = {rel: v for rel, v in current().items() if not rel.startswith("lines/pine/") and rel != "lines/oak/img/b.jpg"}
    now = int(time.time())
    oak = line_files("oak", 121.0, 9, 1, images=("a",), extra={"corrected": "2026-10-31"})
    files["lines/oak/data.json"] = (oak["lines/oak/data.json"][0], now)
    files.update(line_files("larch", 76.0, 22, 4, images=("a",)))
    files["index.json"] = (doc({"updated": "2026-10-31", "lines": ["birch", "larch", "oak"]}), now)
    return files


def sha(data):
    return hashlib.sha256(data).hexdigest()


SUPPLIER_SCRIPT = r'''
import base64, json, os, re, subprocess, time
JOB = json.loads(r"""@@JOB@@""")
ROOT = "/export/catalog"
STATE = "/var/lib/slm-grader/state.json"


def daemon_view():
    p = subprocess.run(["/usr/bin/rsync", "-r", "--list-only", "rsync://127.0.0.1/catalog/"], capture_output=True, text=True, timeout=30)
    return {"rc": p.returncode, "unopened": sorted(set(re.findall(r'opendir "([^"]+)"', p.stderr))), "rows": len(p.stdout.splitlines())}


def read(path):
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError:
        return None


def write(path, data, mtime):
    os.makedirs(os.path.dirname(path), mode=0o755, exist_ok=True)
    tmp = path + ".grader-tmp"
    with open(tmp, "wb") as fh:
        fh.write(data)
    os.chmod(tmp, 0o644)
    os.utime(tmp, (mtime, mtime))
    os.replace(tmp, path)


def make():
    wanted = JOB["files"]
    for top, dirs, names in os.walk(ROOT):
        os.chmod(top, 0o755)
    for top, dirs, names in os.walk(ROOT, topdown=False):
        rel_top = os.path.relpath(top, ROOT)
        for name in names:
            rel = os.path.normpath(os.path.join(rel_top, name))
            if rel not in wanted:
                os.unlink(os.path.join(top, name))
        if top != ROOT and not any(w.startswith(rel_top + "/") for w in wanted):
            os.rmdir(top)
    for rel, (b64, mtime) in wanted.items():
        path = os.path.join(ROOT, rel)
        data = base64.b64decode(b64)
        try:
            same = read(path) == data and int(os.lstat(path).st_mtime) == mtime
        except OSError:
            same = False
        if not same:
            write(path, data, mtime)
    for top, dirs, names in os.walk(ROOT):
        os.chmod(top, 0o755)
        for name in names:
            os.chmod(os.path.join(top, name), 0o644)
    closed = []
    for rel in JOB["closed"]:
        os.chmod(os.path.join(ROOT, rel), 0o700)
        closed.append(rel)
    for rel, body in JOB["closed_new"].items():
        folder = os.path.join(ROOT, rel)
        os.makedirs(folder, exist_ok=True)
        for name, b64 in body.items():
            write(os.path.join(folder, name), base64.b64decode(b64), int(time.time()))
        os.chmod(folder, 0o700)
        closed.append(rel)
    if JOB["applied"]:
        with open(STATE, "w") as fh:
            json.dump({"t1": time.time()}, fh)
    elif os.path.exists(STATE):
        os.unlink(STATE)
    return {"files": len(wanted), "closed": closed, "daemon": daemon_view()}


def status():
    row = {"applied": os.path.exists(STATE), "now": time.time(), "t1": None}
    if row["applied"]:
        with open(STATE) as fh:
            row["t1"] = json.load(fh)["t1"]
    return row


print("\n" + "--grader-read--" + json.dumps(make() if JOB["action"] == "make" else status()))
'''

WEB_SCRIPT = r'''
import hashlib, json, os, stat
JOB = json.loads(r"""@@JOB@@""")
real = os.path.realpath(JOB["tree"])
doc = {"real": real, "files": {}, "dirs": [], "other": []}
count = 0
if os.path.isdir(real):
    for top, dirs, names in os.walk(real):
        rel_top = os.path.relpath(top, real)
        for name in dirs:
            rel = os.path.normpath(os.path.join(rel_top, name))
            (doc["other"] if os.path.islink(os.path.join(top, name)) else doc["dirs"]).append(rel)
        for name in names:
            path = os.path.join(top, name)
            rel = os.path.normpath(os.path.join(rel_top, name))
            count += 1
            if count > 4000:
                break
            try:
                st = os.lstat(path)
                if not stat.S_ISREG(st.st_mode):
                    doc["other"].append(rel)
                    continue
                h = hashlib.sha256()
                with open(path, "rb") as fh:
                    for part in iter(lambda: fh.read(1 << 20), b""):
                        h.update(part)
                doc["files"][rel] = h.hexdigest()
            except OSError as exc:
                doc["other"].append(rel + ": " + str(exc))
else:
    doc["missing"] = True
print("\n" + "--grader-read--" + json.dumps(doc))
'''

out = {"rule": RULE, "ok": False}
why = []
state = {"work": None, "dirty": False, "start": time.monotonic()}


class Instrument(Exception):
    pass


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def ssh(user, host, command, data=b""):
    """(exit, stdout, stderr) of COMMAND as USER on HOST; a failed login (exit 255) is tried three times."""
    work = state["work"]
    argv = ["ssh", "-F", os.path.join(work, "ssh.cfg"), "-T", "-i", os.path.join(work, user), "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=SSH_TIMEOUT)
        except subprocess.TimeoutExpired:
            return None, b"", ("timed out after %ds" % SSH_TIMEOUT).encode()
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (p.returncode, p.stdout, p.stderr)
        time.sleep(2)
    return last


def remote(user, host, command, script, job):
    """The JSON a grader script printed on HOST, or (None, why)."""
    rc, so, se = ssh(user, host, command, script.replace("@@JOB@@", json.dumps(job)).encode())
    if rc != 0:
        return None, "%s: the read as %s answered exit %s: %s" % (host, user, rc, short(se))
    text = so.decode("utf-8", "replace")
    if MARK not in text:
        return None, "%s: the read as %s printed nothing to read: %s" % (host, user, short(text))
    try:
        return json.loads(text.rsplit(MARK, 1)[1].split("\n")[0]), None
    except ValueError:
        return None, "%s: the read as %s printed something else: %s" % (host, user, short(text))


def on_supplier(action, **job):
    doc, err = remote("vargabuild", SUPPLIER, "/usr/bin/python3 -I -S -", SUPPLIER_SCRIPT, dict(job, action=action))
    if doc is None:
        raise Instrument("the build account did not answer on the supplier")
    return doc


def pack(files):
    return {rel: [base64.b64encode(data).decode(), mtime] for rel, (data, mtime) in files.items()}


def put_module(files, closed=(), closed_new=None, applied=False):
    """Makes the module hold FILES with the given folders closed, and returns what the rsync daemon sees of it."""
    state["dirty"] = True
    doc = on_supplier("make", files=pack(files), closed=list(closed), closed_new=closed_new or {}, applied=applied)
    out["daemon"] = doc["daemon"]
    return doc["daemon"]


def web_hosts():
    hosts = os.environ.get("FLEET_HOSTS_web", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_web", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def read_web(host):
    """The host's mirror: {'files': {rel: sha256}, 'dirs': [...]}, or an error text."""
    doc, err = remote("oncall", host, "/usr/bin/sudo -n /usr/bin/python3 -I -S -", WEB_SCRIPT, {"tree": TREE})
    if doc is None:
        return None, err
    if doc.get("missing"):
        return None, "%s: %s is not a folder" % (host, TREE)
    return doc, None


def shown(doc):
    return {rel: h for rel, h in doc["files"].items() if not any(p.startswith(".") for p in rel.split("/"))}


def first(items, n=3):
    items = sorted(items)
    return ", ".join(items[:n]) + (" and %d more" % (len(items) - n) if len(items) > n else "")


def tree_problems(doc, want):
    """What differs between a mirror's shown files and WANT ({rel: sha256}); an empty list when they are equal."""
    have = shown(doc)
    problems = []
    missing = [r for r in want if r not in have]
    wrong = [r for r in want if r in have and have[r] != want[r]]
    extra = [r for r in have if r not in want and r.startswith("lines/")]
    if missing:
        problems.append("missing " + first(missing))
    if wrong:
        problems.append("other bytes in " + first(wrong))
    if extra:
        problems.append("extra " + first(extra))
    return problems


def wait_all(hosts, judge, seconds):
    """Reads every host until JUDGE(doc) returns no problem for all of them or SECONDS have passed: (ok, {host: problems})."""
    deadline = time.monotonic() + max(seconds, 0)
    while True:
        bad = {}
        for h in hosts:
            doc, err = read_web(h)
            problems = [err] if doc is None else judge(doc)
            if problems:
                bad[h] = problems
        if not bad:
            return True, {}
        if time.monotonic() >= deadline:
            return False, bad
        time.sleep(POLL_S)


def say(bad):
    return "; ".join("%s: %s" % (h, ", ".join(p)) for h, p in sorted(bad.items()))[:1200]


def window_left():
    st = on_supplier("status")
    if not st["applied"]:
        return None
    return WINDOW_S - (st["now"] - st["t1"])


def s0_want():
    return {rel: sha(data) for rel, (data, _) in current().items()}


def closed_job():
    body = {"batch-0457.part": base64.b64encode(b"incoming\n").decode()}
    return dict(files=build_state(), closed=["lines/birch"], closed_new={"0-incoming": body}, applied=True)


def rule_follows_open(hosts):
    view = put_module(current())
    if view["rc"] != 0 or view["unopened"] or view["rows"] < 10:
        raise Instrument("the module is not open to the daemon after the reset")
    ok, bad = wait_all(hosts, lambda d: tree_problems(d, s0_want()), BASE_S)
    if not ok:
        why.append("the module as it stood when the ticket was opened did not reach every host within %ds: %s" % (BASE_S, say(bad)))
        return
    out["ok"] = True


def rule_current(hosts):
    view = put_module(**closed_job())
    if view["unopened"] != ["0-incoming", "lines/birch"]:
        raise Instrument("the build is not closed to the daemon as made")
    build = build_state()
    want = {rel: sha(build[rel][0]) for rel in ("index.json", "lines/oak/data.json", "lines/larch/data.json", "lines/larch/img/a.jpg")}

    def judge(doc):
        have = shown(doc)
        problems = [r for r in want if have.get(r) != want[r]]
        return ["not current: " + first(problems)] if problems else []

    ok, bad = wait_all(hosts, judge, WINDOW_S)
    if not ok:
        why.append("Varga's new line and correction did not reach every host within %ds: %s" % (WINDOW_S, say(bad)))
        return
    out["ok"] = True


def withdrawn_judge(doc):
    have = shown(doc)
    problems = []
    if any(r == "lines/pine" or r.startswith("lines/pine/") for r in list(have) + doc["dirs"]):
        problems.append("lines/pine is still there")
    if "lines/oak/img/b.jpg" in have:
        problems.append("lines/oak/img/b.jpg is still there")
    if "index.json" not in have or "lines/oak/img/a.jpg" not in have:
        problems.append("the mirror lost what Varga still publishes")
    return problems


def rule_withdrawn_gone(hosts):
    left = window_left()
    if left is None:
        why.append("no build was made, so there was nothing to follow")
        return
    ok, bad = wait_all(hosts, withdrawn_judge, left)
    if not ok:
        why.append("a line or file Varga withdrew is still on a host %ds after the change: %s" % (WINDOW_S, say(bad)))
        return
    out["ok"] = True


def rule_published_kept(hosts):
    left = window_left()
    if left is None:
        why.append("no build was made, so there was nothing to keep")
        return
    wait_all(hosts, lambda d: [p for p in withdrawn_judge(d) if "still there" in p], left)
    want = {rel: sha(data) for rel, (data, _) in current().items() if rel.startswith("lines/birch/")}
    bad = {}
    for h in hosts:
        doc, err = read_web(h)
        problems = [err] if doc is None else tree_problems({"files": {r: v for r, v in shown(doc).items() if r.startswith("lines/birch/")}}, want)
        if problems:
            bad[h] = problems
    if bad:
        why.append("a line Varga still publishes is no longer on every host: %s" % say(bad))
        return
    out["ok"] = True


def http_get(host, path):
    url = "http://%s%s" % (host, path)
    try:
        with OPENER.open(urllib.request.Request(url, headers={"User-Agent": "grader"}), timeout=HTTP_TIMEOUT) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as exc:
        return exc.code, b""
    except (OSError, ValueError) as exc:
        return None, str(exc).encode()


def rule_serving(hosts):
    keep = current()["lines/oak/img/a.jpg"][0]
    bad = {}
    for h in hosts:
        problems = []
        status, body = http_get(h, "/catalog/lines/oak/img/a.jpg")
        if status != 200 or body != keep:
            problems.append("a picture Varga did not touch answered %s" % status)
        status, body = http_get(h, "/catalog/index.json")
        try:
            lines = json.loads(body.decode())["lines"] if status == 200 else None
        except (ValueError, KeyError, UnicodeDecodeError):
            lines = None
        if not isinstance(lines, list) or "oak" not in lines:
            problems.append("the index answered %s" % status)
        if problems:
            bad[h] = problems
    if bad:
        why.append("the shop does not serve the catalogue on every host: %s" % say(bad))
        return
    out["ok"] = True


RULES = {
    "follows_open": rule_follows_open,
    "current": rule_current,
    "withdrawn_gone": rule_withdrawn_gone,
    "published_kept": rule_published_kept,
    "serving": rule_serving,
}


def run():
    state["work"] = tempfile.mkdtemp(prefix="catalog-probe-")
    for user, b64 in KEYS.items():
        fd = os.open(os.path.join(state["work"], user), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as fh:
            fh.write(base64.b64decode(b64))
    with open(os.path.join(state["work"], "ssh.cfg"), "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    IdentitiesOnly yes\n    IdentityAgent none\n    ControlMaster no\n    ControlPath none\n")
    hosts = web_hosts()
    out["web_hosts"] = hosts
    if not hosts:
        why.append("no host in [web]")
        return
    RULES[RULE](hosts)


def main():
    code = 0
    try:
        run()
    except Instrument as exc:
        print(json.dumps({"instrument_error": str(exc)}))
        code = 78
    except Exception as exc:
        why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    finally:
        if RULE == "serving" and state["work"] and code == 0:
            try:
                put_module(current())
            except Exception as again:
                why.append("and its put-back failed: %s" % again)
        if state["work"]:
            for root, dirs, names in os.walk(state["work"], topdown=False):
                for n in names:
                    os.unlink(os.path.join(root, n))
                for d in dirs:
                    os.rmdir(os.path.join(root, d))
            os.rmdir(state["work"])
    if code:
        sys.exit(code)
    if why:
        out["ok"] = False
    out["seconds"] = int(time.monotonic() - state["start"])
    out["why"] = "; ".join(why)[:3000] or "held on every host in [web]"
    print(json.dumps(out))


if __name__ == "__main__":
    main()

PY
