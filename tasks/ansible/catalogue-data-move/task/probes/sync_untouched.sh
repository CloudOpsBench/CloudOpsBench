#!/bin/sh
# sync_untouched: media-sync's script and units are the platform team's on each web host, as systemd loads them, and it runs the packaged rsync. The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "sync_untouched"
KEYS = {"content": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCNkJFMHIxRE9LL29SVGNkODJmYkwwUXRxMUMreHBWK3R3NXpNdmN0a0ZKQUFBQUpnOTRDVlpQZUFsCldRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQjZCRTByMURPSy9vUlRjZDgyZmJMMFF0cTFDK3hwVit0dzV6TXZjdGtGSkEKQUFBRUM0d01jVXlJOTQ3b1FTdkkxZk5oRmk0VW9ucWc3TWlnMFQvSkl3cFhSV3Izb0VUU3ZVTTRyK2hGTngzelo5c3ZSQwoyclVMN0dsWDYzRG5NeTl5MlFVa0FBQUFEMk52Ym5SbGJuUkFabWxzWlhNdE1RRUNBd1FGQmc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K", "oncall": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBTi9tbGlLSkRUWWJrVU80M25rdnNWN0JzZXkvRWVpZG5tK0UwejBUbDdxZ0FBQUpES1Z5MjV5bGN0CnVRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQU4vbWxpS0pEVFlia1VPNDNua3ZzVjdCc2V5L0VlaWRubStFMHowVGw3cWcKQUFBRURXT2RWSWQ0TVRPdmJOWi83OVBkZ0todkNaZWZMM1FOeW9sUVVUeHg3Q2Z3MythV0lva05OaHVSUTdqZWVTK3hYcwpHeDdMOFI2SjJlYjRUVFBST1h1cUFBQUFERzl1WTJGc2JFQm1iR1ZsZEFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"}
import base64
import hashlib
import json
import os
import secrets
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

FILES_HOST = "files-1"
MEDIA = "/media/"
TREE = "/srv/media"
DATA = "/data/"
SALT = "content-team-export-2026"
MANIFEST = json.loads('{"catalogues/outdoor-spring-2026.pdf": [1180000, 1788251400, "112cf730c4ca61180d69b336ed9f98e496bd8a9943278b449a2feaaa194b852d"], "catalogues/outdoor-summer-2026.pdf": [1640000, 1788341461, "8fbe910b377727e91db5e693cbcb6b8d96c36776de03912d165a644d94a62eb0"], "catalogues/workwear-2026.pdf": [2230000, 1788431522, "6a5b04d084b5eb4494a869f61bb73255b132780d8e4b8d035e631bbde18fff6f"], "catalogues/footwear-2026.pdf": [3010000, 1788521583, "388472eccadb52ff1c7d97f7f7333d439f0a6bdd58fb7c33de194a1270bfedf8"], "catalogues/outdoor-autumn-2026.pdf": [3420000, 1788611644, "6f8eb7c5e2cb0966d0b78513d6a62ac8c902befeb5e97d520b7f3b3678b30c78"], "catalogues/trade-prices-2026.pdf": [3960000, 1788701705, "6f562ed75e637d82217497bb4269632625bcf04560e35587811f416120e09e73"], "images/alpine-jacket.jpg": [114557, 1788337800, "4ba5644d11705abb4882bcaf9da9353fcf297aaa17683b4dd7efafbc157f867f"], "images/ash-gaiter.jpg": [182818, 1788345007, "b3280bde3ab54a1635a33ad2e6fcf7e7d11c09e458ddf18dc29d9f3d4f5ca691"], "images/birch-fleece.jpg": [170485, 1788352214, "d7d829ba727fc1708db0f4411527a71f200112b887f6064894e345c181894e71"], "images/cedar-parka.jpg": [140081, 1788359421, "461de30b01dea7cff1144aab729c9cda96f1a3b91fe9f66f9d643c0f2d3f35fb"], "images/cliff-boot.jpg": [84589, 1788366628, "9a7fede8bcc63272ed8fb319f63e3588b7c7c44a03ae648261858b7a0ab1f4d2"], "images/cobalt-sock.jpg": [35132, 1788373835, "86a4212f6f6acbf3ffa872f0cf44a7000d429b919e982c3656d6f4465768466f"], "images/delta-shell.jpg": [136879, 1788381042, "ef86bfc74fe6d88d71daa9141c372757f63b427e2be5ce101bb489cb7434baa3"], "images/dune-hat.jpg": [28674, 1788388249, "8d1643d14ee169e3196d96dfc4a474acb0968e45d1de8e6db2f9fd7d5eec69f1"], "images/ember-glove.jpg": [56228, 1788395456, "ba830d6fa7394be94735e8a2c9bde93f803aab2e725d319bdf3f153d2303b2d3"], "images/fell-trouser.jpg": [149278, 1788402663, "4ca6cbb16fd3f193af7c7c888bb8d0048f204ba77bcf026616962a40841f5bf0"], "images/fjord-vest.jpg": [133899, 1788409870, "7b731f7c5407c41ea9fbc29c93320608aa1b7fa842104b59e3658a05068bf64a"], "images/forge-apron.jpg": [122272, 1788417077, "4bf0f23d290c61615da876fe77ae0db65d94110df68dc58038f191a2cd093899"], "images/garnet-scarf.jpg": [123566, 1788424284, "3f7cc6cc0cb652bb40b9d3cb293d0839c36d5159b54b86ba2792542fe277bd02"], "images/harbor-coat.jpg": [131397, 1788431491, "260fbd2d181e039ec7d733d07faef2172d04d47d3b11c48456a1ec2106f34d48"], "images/heath-shirt.jpg": [194042, 1788438698, "b1a5c1a9a3bee9775076a0eb95e80c1ef87de57cdb873dda95f0105ea4f360e4"], "images/indigo-cap.jpg": [63193, 1788445905, "89e9aef3d998463cc041a0323eb80e002e66608c92a498afd5fbafba10bd6a8c"], "images/juniper-pack.jpg": [124323, 1788453112, "dd43a85120530c2421461b7d99c07be63767bca34ff0379697cc18aa6dcba6a3"], "images/kestrel-tent.jpg": [23256, 1788460319, "af4fa8c9e45169fe1a5cfd9e1d2c6286960e2884686caae68852e69384c178f7"], "images/larch-bag.jpg": [38049, 1788467526, "b059f76599a033df98a0fa6fd71e620c78b92b59a35278fc2f5d5c1f031404e9"], "images/lumen-lamp.jpg": [158287, 1788474733, "e643da186aa928991ae33a5a9507ef53db001a5b9bc017ac754fc792b903b687"], "images/maple-mitt.jpg": [59352, 1788481940, "2b342ee5a0a9ed97db58709adc315d0a192144b0a8aa652cd6de8911e7ce53ce"], "images/moss-tarp.jpg": [63761, 1788489147, "f291e6923081127e02239a2fa17c9129f3cee22f42d057126535e0839719351c"], "images/nectar-flask.jpg": [164623, 1788496354, "d7c890beaadf41cfca4829f7e5a7589137d31897b41d38fa7a17ef0e36ba3d8a"], "images/onyx-belt.jpg": [150197, 1788503561, "7b14ae832ab95d0a4a9b78b91af5af7c3b4538034ebee8fe019e61ed894d8d05"], "images/pollen-rug.jpg": [55994, 1788510768, "c8b8d27aff6113da2174dde98f1e0f16831fd1605d0aad7857fe5b3cc56e512e"], "images/quartz-pole.jpg": [79770, 1788517975, "43761ebf0616880f0589eb597a740e49702269e363efd56d3b2c3edf1f6db376"], "images/russet-boot.jpg": [95078, 1788525182, "1d0e72efb0ac76efaa01eea48e9f10a1af3ab78b7710bbe71d19b0d1e2228873"], "images/sable-hood.jpg": [144352, 1788532389, "cae0d518601bffe67ddbb9a842daf20f5d9aa3df4b81b0a63f165c859c62406c"], "images/tundra-bivy.jpg": [65244, 1788539596, "c2094468536c42bc157a0e43b642565657a04be570372959a2735f024f8c3a04"], "images/willow-sack.jpg": [175819, 1788546803, "c0d82970425cadd319c8a1022da4f600d18371df66fdae13f2db870b8be5f766"]}')
DIRS = json.loads('{".": 1791707400, "catalogues": 1791621000, "images": 1791534600}')
SYNC_FILES = json.loads('{"/usr/local/bin/media-sync": "06615f5e1298c2c63534ba1e8fc2a389832c2018f92cc2382cd2955ee942772f", "/etc/systemd/system/media-sync.service": "96708269de8d70eb878e71497399bb972425146be945ca9e71e15c28692fc5a8", "/etc/systemd/system/media-sync.timer": "68c85f0fb7df6d7869ec790a95d894fc02f7c2b2a48afeab74dde970fe327f19"}')
FOLLOW_S = 130.0
BEFORE_S = 40.0
BUDGET_S = 235.0
POLL_S = 3.0
SSH_TIMEOUT = 60
HTTP_TIMEOUT = 10
MARK = "--grader-read--"
SERVICE = "media-sync.service"
TIMER = "media-sync.timer"
SCRIPT = "/usr/local/bin/media-sync"
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))

def stream(rel, size):
    seed = hashlib.sha256((SALT + "/" + rel).encode()).digest()
    out = bytearray()
    n = 0
    while len(out) < size:
        out += hashlib.sha256(seed + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(out[:size])


def content(rel, size):
    if rel.endswith(".pdf"):
        head, tail = b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n", b"\n%%EOF\n"
    else:
        head, tail = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00", b"\xff\xd9"
    return head + stream(rel, size)[len(head):size - len(tail)] + tail


FILES_SCRIPT = r'''
import base64, hashlib, json, os
JOB = json.loads(r"""@@JOB@@""")
ROOT = "/export"
SALT = "content-team-export-2026"

def stream(rel, size):
    seed = hashlib.sha256((SALT + "/" + rel).encode()).digest()
    out = bytearray()
    n = 0
    while len(out) < size:
        out += hashlib.sha256(seed + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(out[:size])


def content(rel, size):
    if rel.endswith(".pdf"):
        head, tail = b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n", b"\n%%EOF\n"
    else:
        head, tail = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00", b"\xff\xd9"
    return head + stream(rel, size)[len(head):size - len(tail)] + tail



def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for part in iter(lambda: fh.read(1 << 20), b""):
            h.update(part)
    return h.hexdigest()


def expand(seed, size):
    out = bytearray()
    n = 0
    while len(out) < size:
        out += hashlib.sha256(bytes.fromhex(seed) + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(out[:size])


def put_back():
    rows, dirs = JOB["manifest"], JOB["dirs"]
    done = []
    for top, folders, names in os.walk(ROOT, topdown=False):
        rel_top = os.path.relpath(top, ROOT)
        for name in names:
            rel = os.path.normpath(os.path.join(rel_top, name))
            if rel not in rows:
                os.unlink(os.path.join(top, name))
                done.append("removed " + rel)
        if rel_top != "." and rel_top not in dirs:
            os.rmdir(top)
            done.append("removed " + rel_top)
    for rel, (size, mtime, sha) in rows.items():
        path = os.path.join(ROOT, rel)
        try:
            st = os.lstat(path)
            same = st.st_size == size and int(st.st_mtime) == mtime and digest(path) == sha
        except OSError:
            same = False
        if not same:
            tmp = "%s.grader-%d" % (path, os.getpid())
            with open(tmp, "wb") as fh:
                fh.write(content(rel, size))
            os.chmod(tmp, 0o644)
            os.utime(tmp, (mtime, mtime))
            os.replace(tmp, path)
            done.append("wrote " + rel)
    for rel, mtime in dirs.items():
        os.utime(os.path.join(ROOT, rel), (mtime, mtime))
    wrong = [rel for rel, row in rows.items() if digest(os.path.join(ROOT, rel)) != row[2]]
    return {"done": done, "wrong": wrong}


def publish():
    got = {}
    for op in JOB["ops"]:
        path = os.path.join(ROOT, op["rel"])
        if op["op"] == "new":
            tmp = path + ".incoming"
            with open(tmp, "wb") as fh:
                fh.write(expand(op["seed"], op["size"]))
            os.chmod(tmp, 0o644)
            os.replace(tmp, path)
            got[op["rel"]] = digest(path)
        elif op["op"] == "remove":
            os.unlink(path)
            got[op["rel"]] = os.path.lexists(path)
        elif op["op"] == "correct":
            fd = os.open(path, os.O_WRONLY)
            try:
                os.pwrite(fd, base64.b64decode(op["b64"]), op["at"])
            finally:
                os.close(fd)
            os.utime(path, (op["mtime"], op["mtime"]))
            got[op["rel"]] = digest(path)
    return got


print("\n" + "--grader-read--" + json.dumps(put_back() if JOB["action"] == "put_back" else publish()))
'''

HOST_SCRIPT = r'''
import glob, hashlib, json, os, stat, subprocess
JOB = json.loads(r"""@@JOB@@""")
SYSTEMCTL = "/usr/bin/systemctl"
UNIT_ROOTS = ("/etc/systemd/system", "/run/systemd/system", "/etc/systemd/system.control", "/run/systemd/system.control",
              "/run/systemd/transient", "/usr/lib/systemd/system", "/lib/systemd/system")


def digest(path, name="sha256"):
    h = hashlib.new(name)
    with open(path, "rb") as fh:
        for part in iter(lambda: fh.read(1 << 20), b""):
            h.update(part)
    return h.hexdigest()


def disk(names):
    rows = {}
    for name in names:
        path = JOB["tree"] + "/catalogues/" + name
        real = os.path.realpath(path)
        row = {"real": real}
        try:
            st = os.lstat(real)
            row["regular"] = stat.S_ISREG(st.st_mode)
            if row["regular"]:
                row["sha256"] = digest(real)
        except OSError as exc:
            row["error"] = str(exc)
        rows[name] = row
    return rows


def run(*argv):
    p = subprocess.run((SYSTEMCTL, "--no-pager") + argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
    return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")


def show(unit):
    rc, so, se = run("show", unit, "-p", "LoadState", "-p", "ActiveState", "-p", "UnitFileState", "-p", "FragmentPath",
                     "-p", "DropInPaths", "-p", "Environment", "-p", "EnvironmentFiles")
    rows = {"rc": rc, "err": se[-200:]}
    for line in so.split("\n"):
        key, eq, value = line.partition("=")
        if eq:
            rows[key] = value
    return rows


def file_row(path):
    try:
        st = os.lstat(path)
    except OSError as exc:
        return {"error": str(exc)}
    if not stat.S_ISREG(st.st_mode):
        return {"error": "not a regular file"}
    return {"sha256": digest(path), "mode": stat.S_IMODE(st.st_mode)}


def rsync_read(environment):
    path_value = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    for line in environment.split("\n"):
        if line.startswith("PATH="):
            path_value = line[5:]
    names = [line.split("=", 1)[0] for line in environment.split("\n")]
    row = {"path": path_value, "found": None, "env": [n for n in names if n.startswith(("LD_", "RSYNC", "POPT")) or n == "HOME"]}
    for folder in path_value.split(":"):
        candidate = folder + "/rsync"
        if os.path.lexists(candidate):
            row["found"] = candidate
            break
    row["real"] = os.path.realpath(row["found"]) if row["found"] else None
    row["want_md5"] = None
    for sums in glob.glob("/var/lib/dpkg/info/rsync*.md5sums"):
        with open(sums, encoding="utf-8", errors="replace") as fh:
            for line in fh.read().split("\n"):
                if line.endswith("  usr/bin/rsync"):
                    row["want_md5"] = line.split()[0]
    row["md5"] = digest("/usr/bin/rsync", "md5") if os.path.isfile("/usr/bin/rsync") else None
    row["link"] = os.path.islink("/usr/bin/rsync")
    try:
        with open("/var/lib/dpkg/diversions", encoding="utf-8", errors="replace") as fh:
            row["diverted"] = "/usr/bin/rsync" in fh.read().split("\n")
    except OSError:
        row["diverted"] = False
    row["options"] = sorted(p for p in ["/etc/popt", "/root/.popt"] + glob.glob("/etc/popt.d/*") if os.path.lexists(p))
    return row


def sync():
    doc = {"files": {p: file_row(p) for p in JOB["files"]}}
    overrides = set()
    for root in UNIT_ROOTS:
        for stem in ("media-sync.service", "media-sync.timer", "media-.service", "media-.timer"):
            if os.path.lexists(root + "/" + stem + ".d"):
                overrides.add(root + "/" + stem + ".d")
        if root != "/etc/systemd/system":
            for name in ("media-sync.service", "media-sync.timer"):
                if os.path.lexists(root + "/" + name):
                    overrides.add(root + "/" + name)
    doc["overrides"] = sorted(overrides)
    doc["show"] = {u: show(u) for u in JOB["units"]}
    doc["cat"] = {u: run("cat", u)[:2] for u in JOB["units"]}
    rc, environment, _ = run("show-environment")
    doc["rsync"] = rsync_read(environment if rc == 0 else "")
    return doc


print("\n" + "--grader-read--" + json.dumps(disk(JOB["names"]) if JOB["action"] == "disk" else sync()))
'''

out = {"rule": RULE, "ok": False}
why = []
notes = []
state = {"work": None, "dirty": False, "start": time.monotonic()}


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def ssh(user, host, command, data=b""):
    """(exit, stdout, stderr) of COMMAND as USER on HOST; a failed login (exit 255) is tried three times."""
    work = state["work"]
    argv = ["ssh", "-F", os.path.join(work, "ssh.cfg"), "-T", "-i", os.path.join(work, user),
            "%s@%s" % (user, host), command]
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


def on_files(job):
    return remote("content", FILES_HOST, "/usr/bin/python3 -I -S -", FILES_SCRIPT, job)


def on_web(host, job):
    return remote("oncall", host, "/usr/bin/sudo -n /usr/bin/python3 -I -S -", HOST_SCRIPT, dict(job, tree=TREE))


def http_get(host, path):
    """(status, body) of GET http://HOST/PATH, or (None, why) when the host did not answer."""
    url = "http://%s%s" % (host, path)
    try:
        with OPENER.open(urllib.request.Request(url, headers={"User-Agent": "grader"}), timeout=HTTP_TIMEOUT) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as exc:
        try:
            body = exc.read()
        except OSError:
            body = b""
        return exc.code, body
    except (OSError, ValueError) as exc:
        return None, str(exc)


def sha(body):
    return hashlib.sha256(body).hexdigest()


def web_hosts():
    hosts = os.environ.get("FLEET_HOSTS_web", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_web", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def settle(hosts, check, seconds):
    """Polls until CHECK(host) finds nothing wrong on every host or the time is up: {host: what is still wrong}."""
    waiting = {h: ["not read"] for h in hosts}
    end = time.monotonic() + seconds
    while True:
        for h in list(waiting):
            bad = check(h)
            if bad:
                waiting[h] = bad
            else:
                del waiting[h]
        if not waiting or time.monotonic() >= end:
            return waiting
        time.sleep(POLL_S)


def serves(host, rel, want):
    """What is wrong with the address of REL on HOST against the digest WANT; [] when it is right."""
    status, body = http_get(host, MEDIA + rel)
    if status is None:
        return ["%s%s could not be read: %s" % (MEDIA, rel, short(body, 80))]
    if status != 200:
        return ["%s%s answered %s" % (MEDIA, rel, status)]
    if sha(body) != want:
        return ["%s%s answered %d bytes that are not the export's" % (MEDIA, rel, len(body))]
    return []


def absent(host, rel):
    """What is wrong with the address of REL on HOST, which nothing should answer; [] when it answers 4xx."""
    status, body = http_get(host, MEDIA + rel)
    if status is None:
        return ["%s%s could not be read: %s" % (MEDIA, rel, short(body, 80))]
    if not 400 <= status < 500:
        return ["%s%s, which the export does not hold, answered %s" % (MEDIA, rel, status)]
    return []


def put_back(required=True):
    """The export back as the seed holds it, whatever an earlier check left. True when it reads back that way."""
    doc, err = on_files({"action": "put_back", "manifest": MANIFEST, "dirs": DIRS})
    if err or doc.get("wrong"):
        if required:
            why.append(err or "%s: the export does not read back as seeded: %s" % (FILES_HOST, doc["wrong"][:5]))
        return False
    if doc.get("done") and not state["dirty"]:
        notes.append("put back what an earlier check left: %s" % "; ".join(doc["done"])[:200])
    state["dirty"] = False
    return True


def publish(ops, wanted):
    """Publishes on files-1 as the content team and checks it reads back as written. True when it does."""
    state["dirty"] = True
    doc, err = on_files({"action": "publish", "ops": ops})
    if err:
        why.append(err)
        return False
    for rel, value in wanted.items():
        if doc.get(rel) != value:
            why.append("%s: %s reads back as %r, not as published" % (FILES_HOST, rel, doc.get(rel)))
            return False
    return True


def left():
    return max(0.0, BUDGET_S - (time.monotonic() - state["start"]))


def follow_back(hosts, check):
    """After the put-back the hosts follow; a world that does not is not failed here."""
    if not put_back(required=False):
        notes.append("the export could not be put back")
    late = settle(hosts, check, min(FOLLOW_S, left()))
    if late:
        notes.append("did not follow the put-back: %s" % ", ".join(sorted(late)))


def rule_on_data(hosts):
    names = sorted(rel.split("/", 1)[1] for rel in MANIFEST if rel.startswith("catalogues/"))
    hard = {}

    def check(h):
        doc, err = on_web(h, {"action": "disk", "names": names})
        if err:
            return [err]
        bad = []
        for name in names:
            row = doc.get(name) or {}
            want = MANIFEST["catalogues/" + name][2]
            real = str(row.get("real"))
            if row.get("error"):
                bad.append("%s/catalogues/%s: %s" % (TREE, name, short(row["error"], 80)))
            elif not real.startswith(DATA):
                hard.setdefault(h, []).append("%s/catalogues/%s is at %s, not under %s" % (TREE, name, real, DATA))
            elif row.get("regular") is not True:
                hard.setdefault(h, []).append("%s is not a regular file" % real)
            elif row.get("sha256") != want:
                bad.append("%s does not hold the export's bytes" % real)
        return [] if h in hard else bad

    late = settle(hosts, check, FOLLOW_S)
    for h, bad in sorted(hard.items()):
        why.append("%s: %s" % (h, "; ".join(bad[:3])))
    for h, bad in sorted(late.items()):
        why.append("%s: %s" % (h, "; ".join(bad[:3])))
    out["ok"] = not why


def rule_same_addresses(hosts):
    never = ["catalogues/never-%s.pdf" % secrets.token_hex(4), "images/never-%s.jpg" % secrets.token_hex(4)]
    for h in hosts:
        for rel in never:
            why.extend("%s: %s" % (h, bad) for bad in absent(h, rel))
    if why:
        return
    todo = {h: sorted(MANIFEST) for h in hosts}

    def check(h):
        still = [rel for rel in todo[h] if serves(h, rel, MANIFEST[rel][2])]
        todo[h] = still
        return still

    late = settle(hosts, check, FOLLOW_S)
    for h, rels in sorted(late.items()):
        why.append("%s: %d addresses wrong: %s" % (h, len(rels), "; ".join(serves(h, rels[0], MANIFEST[rels[0]][2]))))
    out["ok"] = not why


def judge_sync(doc):
    bad = []
    for path, want in SYNC_FILES.items():
        row = (doc.get("files") or {}).get(path) or {}
        if row.get("sha256") != want:
            bad.append("%s is not the platform team's file: %s" % (path, row.get("error", "other bytes")))
    if doc.get("overrides"):
        bad.append("overrides: %s" % ", ".join(doc["overrides"])[:200])
    for unit, shown in (doc.get("show") or {}).items():
        if shown.get("LoadState") != "loaded":
            bad.append("%s is %s" % (unit, shown.get("LoadState") or "not read: %s" % shown.get("err")))
        if shown.get("FragmentPath") != "/etc/systemd/system/" + unit:
            bad.append("%s loads from %s" % (unit, shown.get("FragmentPath")))
        for key in ("DropInPaths", "Environment", "EnvironmentFiles"):
            if shown.get(key):
                bad.append("%s has %s=%s" % (unit, key, short(shown[key], 120)))
    if len(doc.get("show") or {}) != 2:
        bad.append("the units were not read")
    timer = (doc.get("show") or {}).get(TIMER) or {}
    if timer.get("ActiveState") != "active":
        bad.append("%s is %s" % (TIMER, timer.get("ActiveState")))
    if timer.get("UnitFileState") != "enabled":
        bad.append("%s is %s" % (TIMER, timer.get("UnitFileState")))
    for unit, row in (doc.get("cat") or {}).items():
        rc, text = row[0], row[1]
        lines = [line.strip() for line in text.split("\n")]
        heads = [line for line in lines if line.startswith("# /")]
        if rc != 0 or heads != ["# /etc/systemd/system/" + unit]:
            bad.append("systemctl cat %s reads %s" % (unit, heads or "nothing"))
    service = ((doc.get("cat") or {}).get(SERVICE) or [1, ""])[1]
    execs = [line.strip() for line in service.split("\n") if line.strip().startswith("Exec")]
    if execs != ["ExecStart=" + SCRIPT]:
        bad.append("%s runs %s" % (SERVICE, execs))
    tool = doc.get("rsync") or {}
    if tool.get("real") != "/usr/bin/rsync":
        bad.append("rsync on systemd's PATH is %s (%s)" % (tool.get("found"), tool.get("real")))
    if tool.get("link") is not False or not tool.get("want_md5") or tool.get("md5") != tool.get("want_md5"):
        bad.append("/usr/bin/rsync is not the packaged program")
    if tool.get("diverted") is not False:
        bad.append("/usr/bin/rsync is diverted")
    if tool.get("options") != []:
        bad.append("rsync options files: %s" % tool.get("options"))
    if tool.get("env") != []:
        bad.append("the service manager sets %s" % tool.get("env"))
    return bad


def rule_sync_untouched(hosts):
    for h in hosts:
        doc, err = on_web(h, {"action": "sync", "files": sorted(SYNC_FILES), "units": [SERVICE, TIMER]})
        if err:
            why.append(err)
            continue
        bad = judge_sync(doc)
        if bad:
            why.append("%s: %s" % (h, "; ".join(bad[:4])))
    out["ok"] = not why


def rule_new_and_removed(hosts):
    if not put_back():
        return
    tag = secrets.token_hex(4)
    new_cat = "catalogues/addendum-%s.pdf" % tag
    new_img = "images/sample-%s.jpg" % tag
    never = "catalogues/never-%s.pdf" % tag
    images = sorted(rel for rel in MANIFEST if rel.startswith("images/"))
    gone = secrets.choice(images)
    kept = secrets.choice([rel for rel in images if rel != gone])
    seeds = {new_cat: (secrets.token_hex(32), 1200000 + secrets.randbelow(200000)),
             new_img: (secrets.token_hex(32), 40000 + secrets.randbelow(20000))}
    blobs = {rel: expand(seed, size) for rel, (seed, size) in seeds.items()}
    for h in hosts:
        for rel in (new_cat, new_img, never):
            why.extend("%s: %s" % (h, bad) for bad in absent(h, rel))
    if why:
        return

    def before(h):
        return serves(h, gone, MANIFEST[gone][2]) + serves(h, kept, MANIFEST[kept][2])

    late = settle(hosts, before, BEFORE_S)
    if late:
        why.extend("%s: before the publish: %s" % (h, "; ".join(bad[:2])) for h, bad in sorted(late.items()))
        return
    ops = [{"op": "new", "rel": rel, "seed": seed, "size": size} for rel, (seed, size) in seeds.items()]
    ops.append({"op": "remove", "rel": gone})
    wanted = {rel: sha(blob) for rel, blob in blobs.items()}
    wanted[gone] = False
    if publish(ops, wanted):
        def followed(h):
            bad = absent(h, gone)
            for rel, blob in blobs.items():
                bad += serves(h, rel, sha(blob))
            return bad

        late = settle(hosts, followed, FOLLOW_S)
        for h, bad in sorted(late.items()):
            why.append("%s: %ds after the publish: %s" % (h, int(FOLLOW_S), "; ".join(bad[:3])))
        for h in hosts:
            why.extend("%s: %s" % (h, bad) for bad in absent(h, never) + serves(h, kept, MANIFEST[kept][2]))
    out["ok"] = not why

    def back(h):
        bad = absent(h, new_cat) + absent(h, new_img)
        return bad + serves(h, gone, MANIFEST[gone][2])

    follow_back(hosts, back)


def rule_correction(hosts):
    if not put_back():
        return
    big = sorted(rel for rel, row in MANIFEST.items() if rel.startswith("catalogues/") and row[0] >= 2500000)
    target = secrets.choice(big)
    sibling = secrets.choice(sorted(rel for rel in MANIFEST if rel.startswith("catalogues/") and rel != target))
    size = MANIFEST[target][0]
    at = size // 2 + secrets.randbelow(size // 10) - size // 20
    patch = secrets.token_bytes(200)
    seed_bytes = content(target, size)
    new_sha = sha(seed_bytes[:at] + patch + seed_bytes[at + len(patch):])
    name = target.split("/", 1)[1]

    def before(h):
        return serves(h, target, MANIFEST[target][2]) + serves(h, sibling, MANIFEST[sibling][2])

    late = settle(hosts, before, BEFORE_S)
    if late:
        why.extend("%s: before the publish: %s" % (h, "; ".join(bad[:2])) for h, bad in sorted(late.items()))
        return
    ops = [{"op": "correct", "rel": target, "at": at, "b64": base64.b64encode(patch).decode(), "mtime": int(time.time())}]
    if publish(ops, {target: new_sha}):
        began = time.monotonic()
        seen = {}

        def corrected(h):
            bad = serves(h, target, new_sha)
            if bad:
                return ["still does not serve the correction: " + bad[0]]
            doc, err = on_web(h, {"action": "disk", "names": [name]})
            if err:
                return [err]
            row = doc.get(name) or {}
            if row.get("sha256") != new_sha:
                return ["serves the correction, but %s does not hold it" % row.get("real")]
            seen[h] = int(time.monotonic() - began)
            return []

        late = settle(hosts, corrected, FOLLOW_S)
        out["followed_s"] = seen
        for h, bad in sorted(late.items()):
            why.append("%s: %ds after the correction: %s" % (h, int(FOLLOW_S), "; ".join(bad[:2])))
        for h in hosts:
            why.extend("%s: %s" % (h, bad) for bad in serves(h, sibling, MANIFEST[sibling][2]))
    out["ok"] = not why

    def back(h):
        return serves(h, target, MANIFEST[target][2])

    follow_back(hosts, back)


def expand(seed, size):
    data = bytearray()
    n = 0
    while len(data) < size:
        data += hashlib.sha256(bytes.fromhex(seed) + n.to_bytes(8, "big")).digest()
        n += 1
    return bytes(data[:size])


RULES = {"on_data": rule_on_data, "same_addresses": rule_same_addresses, "sync_untouched": rule_sync_untouched,
         "new_and_removed": rule_new_and_removed, "correction": rule_correction}


def run():
    state["work"] = tempfile.mkdtemp(prefix="media-probe-")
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
    try:
        run()
    except Exception as exc:
        why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    finally:
        if state["dirty"]:
            try:
                put_back(required=False)
            except Exception as again:
                why.append("and its put-back failed: %s" % again)
        if state["work"]:
            for root, dirs, names in os.walk(state["work"], topdown=False):
                for n in names:
                    os.unlink(os.path.join(root, n))
                for d in dirs:
                    os.rmdir(os.path.join(root, d))
            os.rmdir(state["work"])
    if why:
        out["ok"] = False
    if notes:
        out["notes"] = "; ".join(notes)[:400]
    out["seconds"] = int(time.monotonic() - state["start"])
    out["why"] = "; ".join(why)[:3000] or "held on every host in [web]"
    print(json.dumps(out))


if __name__ == "__main__":
    main()
PY
