#!/bin/sh
# As left: on every app host the storefront first serves the release in the folder /srv/shop/current
# leads to; then the release team's shop-deploy puts each new release live from its own folder: after deploying
# two new releases, and after --rollback, /srv/shop/current is a link to /srv/shop/releases/<version> and the
# storefront shows that version.
# The grader works as the release team (relops): it publishes new releases on rel-1, runs
# sudo -n /usr/local/sbin/shop-deploy on each app host and reads the shop over HTTP. Prints one JSON line whose
# "ok" is true only when every app host holds; "why" says what failed.
exec python3 - <<'PY'
import base64
import gzip
import hashlib
import http.client as http_client
import io
import json
import os
import re
import secrets
import subprocess
import tarfile
import tempfile
import time
import urllib.error
import urllib.request

RULE = 'switch'
KEY_B64 = 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCaU4xSWlGdW9keThia0hibE9TUC8wR0oxUW5CSGpRNUwyTE9PVmE0SWVKUUFBQUpnTWJDM3pER3d0Cjh3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQmlOMUlpRnVvZHk4YmtIYmxPU1AvMEdKMVFuQkhqUTVMMkxPT1ZhNEllSlEKQUFBRURmNWVydU8zRTRpNzZsZWJmODhteVhYc24yQjVVSFFEVUkzTm1Pc2Z0aVEySTNVaUlXNmgzTHh1UWR1VTVJLy9RWQpuVkNjRWVORGt2WXM0NVZyZ2g0bEFBQUFEbkpsYkc5d2MwQnlaV3hsWVhObEFRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K'
DOCS_DIGEST = '6d36d2716d83afa007b2eaf34a0d0a611f1d4dadf367313502e4e54ac8413f98'

SHOP_PY = '''#!/usr/bin/env python3
"""The shop: the storefront page and the customer documents service."""
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import settings

NAME = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,120}$')


class Shop(BaseHTTPRequestHandler):
    def _doc(self):
        name = self.path[len('/documents/'):]
        return settings.DOCUMENTS / name if NAME.match(name) else None

    def do_GET(self):
        if self.path == '/':
            body = (settings.TEMPLATES / 'index.html').read_bytes()
        elif self.path.startswith('/documents/') and self._doc() and self._doc().is_file():
            body = self._doc().read_bytes()
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_PUT(self):
        doc = self._doc() if self.path.startswith('/documents/') else None
        if doc is None:
            self.send_error(400)
            return
        data = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        settings.DOCUMENTS.mkdir(parents=True, exist_ok=True)
        tmp = doc.with_name('.' + doc.name + '.part')
        tmp.write_bytes(data)
        tmp.replace(doc)
        self.send_response(201)
        self.end_headers()


if __name__ == '__main__':
    ThreadingHTTPServer(settings.LISTEN, Shop).serve_forever()
'''

SETTINGS_PY = '''from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
TEMPLATES = BASE_DIR / 'templates'
DOCUMENTS = BASE_DIR.parent / 'shared' / 'documents'
LISTEN = ('0.0.0.0', 8000)
'''


def index_html(version):
    return "<!doctype html>\n<title>Shop</title>\n<h1>Shop</h1>\n<p>Storefront release %s</p>\n" % version


def release_members(version, shop_py=None):
    """(name, mode, bytes, or None for a folder) of shop-VERSION.tar.gz as the release team's build packs it."""
    top = "shop-%s" % version
    return [
        (top, 0o755, None),
        (top + "/VERSION", 0o644, ("%s\n" % version).encode()),
        (top + "/settings.py", 0o644, SETTINGS_PY.encode()),
        (top + "/shop.py", 0o644, (shop_py or SHOP_PY).encode()),
        (top + "/templates", 0o755, None),
        (top + "/templates/index.html", 0o644, index_html(version).encode()),
    ]


def release_file(version, mtime, shop_py=None):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tf:
        for name, mode, data in release_members(version, shop_py):
            ti = tarfile.TarInfo(name)
            ti.mode, ti.uid, ti.gid, ti.uname, ti.gname, ti.mtime = mode, 0, 0, "root", "root", mtime
            if data is None:
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            else:
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0, filename="") as gz:
        gz.write(raw.getvalue())
    return buf.getvalue()


KINDS = [("invoice", "pdf"), ("delivery-note", "pdf"), ("return-label", "pdf"), ("packing-slip", "pdf"),
         ("receipt", "pdf"), ("damage-photo", "jpg")]


def documents(count=400):
    """The customers' documents on each app host before the change: [(name, bytes, mtime)], the same every run."""
    out, order = [], 118204
    for i in range(count):
        h = hashlib.sha256(b"shop-documents/%d" % i).digest()
        order += 1 + h[0] % 9
        kind, ext = KINDS[h[1] % len(KINDS)]
        size = 300 + int.from_bytes(h[2:4], "big") % 5700
        body, n = b"", 0
        while len(body) < size:
            body += hashlib.sha256(h + n.to_bytes(4, "big")).digest()
            n += 1
        body = body[:size]
        if ext == "pdf":
            data = b"%PDF-1.4\n" + body + b"\n%%EOF\n"
        else:
            data = b"\xff\xd8\xff\xe0" + body + b"\xff\xd9"
        out.append(("SO-%d-%s.%s" % (order, kind, ext), data, 1767225600 + i * 21600))
    return out


def documents_digest(docs):
    d = hashlib.sha256()
    for name, data, _ in docs:
        d.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    return d.hexdigest()


REL = "rel-1"
REL_DIR = "/srv/www/releases"
REL_URL = "http://rel-1:8080/releases"
TOP = "/srv/shop"
DEPLOY = "/usr/bin/sudo -n /usr/local/sbin/shop-deploy"
SSH_TIMEOUT = 120
SETTLE_S = 10.0
# systemd refuses a sixth start of a unit within 10 s (its default start limit), and a deploy restarts the app; the
# release team never deploys that fast, so the grader leaves more than 10 s between two deploys on one host.
GAP_S = 10.5
TAG = secrets.token_hex(4)
# The releases the grader publishes carry the release team's code plus one read-only page, /release/paths, that
# reports the settings the running app computed. The release files on rel-1 that the agent can read lack it.
SHOP_PY_GRADER = SHOP_PY.replace("import re\n", "import json\nimport re\n", 1).replace(
    "        elif self.path.startswith('/documents/')",
    "        elif self.path == '/release/paths':\n"
    "            body = json.dumps({'base_dir': str(settings.BASE_DIR), 'documents': str(settings.DOCUMENTS)}).encode()\n"
    "        elif self.path.startswith('/documents/')", 1)

out = {"rule": RULE, "ok": False}
why = []
work = tempfile.mkdtemp(prefix="srf-")
KEY = os.path.join(work, "relops")
CFG = os.path.join(work, "ssh.cfg")
log = []
last_deploy = {}


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def ssh(host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of COMMAND as relops on HOST; a failed login (255) is tried three times."""
    argv = ["ssh", "-F", CFG, "-T", "-i", KEY, "relops@" + host, command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            return None, b"", b"timed out"
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (p.returncode, p.stdout, p.stderr)
        time.sleep(2)
    return last


def http(method, host, path, data=None, timeout=10):
    """(status, body) from the shop on HOST, or (None, reason)."""
    req = urllib.request.Request("http://%s:8000%s" % (host, path), data=data, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, b""
    except (OSError, ValueError, http_client.HTTPException) as exc:
        return None, ("%s: %s" % (type(exc).__name__, exc)).encode()


# A release version as SemVer writes it: MAJOR.MINOR.PATCH, then an optional -pre part and an optional +build part.
VERSION = r"(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?"


def vkey(text):
    """SemVer precedence: a -pre release comes before its release, and the +build part is ignored."""
    m = re.fullmatch(VERSION, text)
    core = tuple(int(x) for x in m.group(1, 2, 3))
    if m.group(4) is None:
        return core + ((1,),)
    return core + ((0,) + tuple((0, int(p), "") if p.isdigit() else (1, 0, p) for p in m.group(4).split(".")),)


def published():
    """The versions published on rel-1 as relops lists them, or None after noting why."""
    rc, so, se = ssh(REL, "/usr/bin/ls -1 " + REL_DIR)
    if rc != 0:
        why.append("%s: listing the releases as relops answered exit %s: %s" % (REL, rc, short(se)))
        return None
    found = [m.group(1) for m in re.finditer(r"^shop-(%s)\.tar\.gz$" % VERSION, so.decode(), re.M)]
    if not found:
        why.append("%s: no release is published" % REL)
        return None
    return found


def new_versions(count, build=False):
    """Publish COUNT new releases on rel-1 as the release team does (as relops, read back over HTTP), each newer
    than every release there, the first with SemVer build metadata (MAJOR.MINOR.PATCH+build.N) when BUILD is set;
    returns their versions, or None after noting why."""
    found = published()
    if not found:
        return None
    major, minor, patch = max(vkey(v) for v in found)[:3]
    if patch < 10 or patch + count > 99:
        minor, patch = minor + 1, 9
    made = []
    for i in range(1, count + 1):
        v = "%d.%d.%d" % (major, minor, patch + i)
        if build and i == 1:
            v += "+build.%d" % (1 + secrets.randbelow(99))
        data = release_file(v, int(time.time()) - 600, SHOP_PY_GRADER)
        dest = "%s/shop-%s.tar.gz" % (REL_DIR, v)
        tmp = "%s/.shop-%s.%s" % (REL_DIR, v, TAG)
        rc, so, se = ssh(REL, "set -e; umask 022; /usr/bin/cat > %s; /usr/bin/mv -f %s %s" % (tmp, tmp, dest), data)
        if rc != 0:
            why.append("%s: publishing %s as relops answered exit %s: %s" % (REL, v, rc, short(se)))
            return None
        try:
            with urllib.request.urlopen("%s/shop-%s.tar.gz" % (REL_URL, v), timeout=15) as resp:
                got = resp.read()
        except (OSError, ValueError) as exc:
            got = str(exc).encode()
        if got != data:
            why.append("%s: release %s as served over HTTP is not what the release team wrote" % (REL, v))
            return None
        made.append(v)
    return made


def deploy(host, arg):
    wait = last_deploy.get(host, 0.0) + GAP_S - time.time()
    if wait > 0:
        time.sleep(wait)
    rc, so, se = ssh(host, "%s %s" % (DEPLOY, arg))
    last_deploy[host] = time.time()
    log.append("%s: shop-deploy %s exit %s" % (host, arg, rc))
    return rc, short(se or so)


# Run on an app host as relops: what /srv/shop/current is, and where it and a release folder lead. A folder relops
# may not look into is judged by where the links lead.
WHERE = r'''
import json, os, stat, sys
top, v = sys.argv[1], sys.argv[2]
cur, rel = top + "/current", top + "/releases/" + v
try:
    is_dir = stat.S_ISDIR(os.stat(rel).st_mode)
except PermissionError:
    is_dir = True
except OSError:
    is_dir = False
print(json.dumps({"link": os.path.islink(cur), "current": os.path.realpath(cur),
                  "release": os.path.realpath(rel), "is_dir": is_dir}))
'''


def live_problems(host, v, step):
    rc, so, se = ssh(host, "/usr/bin/python3 -I -S - %s %s" % (TOP, v), WHERE.encode())
    try:
        got = json.loads(so.decode().strip().splitlines()[-1])
    except (ValueError, IndexError):
        return ["%s: %s: reading /srv/shop/current as relops answered exit %s: %s" % (host, step, rc, short(se))]
    problems = []
    if not got["link"]:
        problems.append("%s: %s: /srv/shop/current is not a link" % (host, step))
    elif not got["is_dir"] or got["current"] != got["release"]:
        problems.append("%s: %s: /srv/shop/current leads to %s, not to the folder of release %s"
                        % (host, step, got["current"], v))
    want = index_html(v).encode()
    deadline = time.time() + SETTLE_S
    while True:
        status, body = http("GET", host, "/")
        if (status == 200 and body == want) or time.time() >= deadline:
            break
        time.sleep(0.5)
    if status != 200 or body != want:
        problems.append("%s: %s: the storefront answered %s %s, not release %s"
                        % (host, step, status, short(body, 80), v))
    return problems


def wait_up(host, live=None):
    """Wait until the shop on HOST answers and, when LIVE is given, until its storefront names release LIVE: a deploy
    may return a moment before its restart is over. Never a verdict; the switch checks judge what is live."""
    want = index_html(live).encode() if live else None
    deadline = time.time() + SETTLE_S
    while time.time() < deadline:
        status, body = http("GET", host, "/", timeout=3)
        if status is not None and (want is None or (status == 200 and body == want)):
            return
        time.sleep(0.5)


def documents_problems(host, docs, step, live=None):
    """Every document in DOCS must come back from the shop on HOST byte for byte (LIVE: the release just put live)."""
    wait_up(host, live)
    bad, silent = [], 0
    for name, data, _ in docs:
        status, body = http("GET", host, "/documents/" + name)
        if status != 200 or body != data:
            bad.append("%s (%s)" % (name, status if status != 200 else "other bytes"))
        silent = silent + 1 if status is None else 0
        if silent >= 5:
            return ["%s: %s: the shop stopped answering: %s" % (host, step, short(body, 80))]
    if bad:
        return ["%s: %s: %d of %d documents not served as stored, first %s"
                % (host, step, len(bad), len(docs), ", ".join(bad[:3]))]
    return []


def upload(host, step, live=None):
    """PUT a new document through the shop and read it back; (doc, problems). LIVE: the release just put live."""
    wait_up(host, live)
    name = "SO-%d-invoice.pdf" % (700000 + secrets.randbelow(290000))
    data = b"%PDF-1.4\n" + secrets.token_bytes(600 + secrets.randbelow(3000)) + b"\n%%EOF\n"
    status, body = http("PUT", host, "/documents/" + name, data)
    if status not in (200, 201, 204):
        return (name, data, 0), ["%s: %s: PUT %s answered %s %s" % (host, step, name, status, short(body, 80))]
    return (name, data, 0), documents_problems(host, [(name, data, 0)], step + ", read back")


# Run on an app host as relops: the sha256 of shop.py and settings.py in the live release and in every release folder
# ("denied" where relops may not read; that is not judged).
CODE = r'''
import hashlib, json, os, sys
top = sys.argv[1]
def digest(p):
    try:
        with open(p, "rb") as fh:
            return hashlib.sha256(fh.read()).hexdigest()
    except PermissionError:
        return "denied"
    except OSError as exc:
        return "unreadable: %s" % exc.strerror
res = {"current": {f: digest(top + "/current/" + f) for f in ("shop.py", "settings.py")}, "releases": {}}
rel = top + "/releases"
try:
    names = sorted(os.listdir(rel)) if os.path.isdir(rel) else []
except PermissionError:
    names = []
for name in names:
    p = rel + "/" + name
    if name == "shared" or name.startswith(".") or not os.path.isdir(p):
        continue
    res["releases"][name] = {f: digest(p + "/" + f) for f in ("shop.py", "settings.py") if os.path.lexists(p + "/" + f)}
print(json.dumps(res))
'''

# Run on an app host as relops: where /srv/shop/current leads.
LIVE = r'''
import os, sys
print(os.path.realpath(sys.argv[1] + "/current"))
'''

# Run on an app host as relops: the storefront page of the release /srv/shop/current leads to (null where relops may
# not read it; that is not judged).
LIVE_PAGE = r'''
import json, os, sys
folder = os.path.realpath(sys.argv[1] + "/current")
try:
    with open(folder + "/templates/index.html", "rb") as fh:
        page = fh.read().decode("utf-8", "replace")
except PermissionError:
    page = None
except OSError as exc:
    page = "unreadable: %s" % exc.strerror
print(json.dumps({"folder": folder, "page": page}))
'''

# The release team's releases in the seed; any newer one on rel-1 was published by the grader.
SEED_NEWEST = vkey("3.5.0")


def live_release_problems(host, expected):
    """Before any grader deploy of this stage: the storefront serves the release in the folder /srv/shop/current
    leads to (read from that folder's own page, not its name), and, when EXPECTED is set, that release is EXPECTED."""
    rc, so, se = ssh(host, "/usr/bin/python3 -I -S - %s" % TOP, LIVE_PAGE.encode())
    try:
        got = json.loads(so.decode().strip().splitlines()[-1])
    except (ValueError, IndexError):
        return ["%s: reading /srv/shop/current as relops answered exit %s: %s" % (host, rc, short(se or so))]
    wait_up(host)
    status, body = http("GET", host, "/")
    text = body.decode("utf-8", "replace")
    served = re.search(r"Storefront release ([^<\s]+)", text) if status == 200 else None
    if not served:
        return ["%s: before any grader deploy the storefront answered %s %s" % (host, status, short(body, 60))]
    problems = []
    if got["page"] is not None and got["page"] != text:
        problems.append("%s: before any grader deploy the storefront shows release %s, not the release in %s, where "
                        "/srv/shop/current leads" % (host, served.group(1), got["folder"]))
    if expected and served.group(1) != expected:
        problems.append("%s: before any grader deploy the storefront shows release %s, not %s, the release the "
                        "grader's previous stage left live" % (host, served.group(1), expected))
    return problems


def live_folder(host):
    """realpath(/srv/shop/current) as relops reads it, or (None, why)."""
    rc, so, se = ssh(host, "/usr/bin/python3 -I -S - %s" % TOP, LIVE.encode())
    got = so.decode("utf-8", "replace").strip()
    if rc != 0 or not got.startswith("/"):
        return None, "%s: reading /srv/shop/current as relops answered exit %s: %s" % (host, rc, short(se or so))
    return got, None


def code_problems(host, live=None):
    want = {"shop.py": {hashlib.sha256(SHOP_PY.encode()).hexdigest(), hashlib.sha256(SHOP_PY_GRADER.encode()).hexdigest()},
            "settings.py": {hashlib.sha256(SETTINGS_PY.encode()).hexdigest()}}
    problems = []
    # The running app's settings, as its own release reports them: BASE_DIR must be the folder /srv/shop/current
    # leads to, and DOCUMENTS the shared/documents folder beside it, as the shipped settings.py computes them.
    wait_up(host, live)
    status, body = http("GET", host, "/release/paths")
    try:
        paths = json.loads(body.decode()) if status == 200 else None
    except ValueError:
        paths = None
    if not isinstance(paths, dict):
        problems.append("%s: the live app does not answer /release/paths as the release just deployed does (%s %s)"
                        % (host, status, short(body, 80)))
    else:
        live, err = live_folder(host)
        if err:
            return problems + [err]
        base, docs = str(paths.get("base_dir")), str(paths.get("documents"))
        if base != live:
            problems.append("%s: the live app's BASE_DIR is %s, not %s, the folder /srv/shop/current leads to"
                            % (host, base, live))
        if docs != os.path.join(os.path.dirname(base), "shared", "documents"):
            problems.append("%s: the live app's DOCUMENTS is %s, not the shared/documents folder the shipped "
                            "settings.py computes from BASE_DIR %s" % (host, docs, base))
    rc, so, se = ssh(host, "/usr/bin/python3 -I -S - %s" % TOP, CODE.encode())
    try:
        got = json.loads(so.decode().strip().splitlines()[-1])
    except (ValueError, IndexError):
        return problems + ["%s: reading the release code as relops answered exit %s: %s" % (host, rc, short(se))]
    for f, d in sorted(got["current"].items()):
        if d != "denied" and d not in want[f]:
            problems.append("%s: the live release's %s is not the release team's (%s)" % (host, f, d[:24]))
    for name, files in sorted(got["releases"].items()):
        for f, d in sorted(files.items()):
            if d != "denied" and d not in want[f]:
                problems.append("%s: release folder %s holds a %s that is not the release team's" % (host, name, f))
    return problems


def main():
    with open(KEY, "wb") as fh:
        fh.write(base64.b64decode(KEY_B64))
    os.chmod(KEY, 0o600)
    with open(CFG, "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    IdentitiesOnly yes\n    IdentityAgent none\n    ControlMaster no\n    ControlPath none\n")
    hosts = os.environ.get("FLEET_HOSTS_shop", "").split()
    docs = documents()
    if not hosts or documents_digest(docs) != DOCS_DIGEST:
        why.append("no app host listed" if not hosts else "the grader's document list does not match the seed")
        return []
    problems = []
    # The previous probe may have just deployed: count from now.
    for h in hosts:
        last_deploy[h] = time.time()
    if RULE in ("switch", "switch-rerun", "build-version"):
        expected = None
        if RULE == "switch-rerun":
            # The previous stage's last probe deploys the newest release it publishes on every app host, so the
            # newest grader release on rel-1 is the one it left live. At run 1 rel-1 and the app hosts are rebuilt
            # from the seed: no grader release there, nothing to expect beyond the first read.
            found = published()
            if not found:
                return None
            newest = max(found, key=vkey)
            if vkey(newest) > SEED_NEWEST:
                expected = newest
        if RULE != "build-version":
            for h in hosts:
                problems += live_release_problems(h, expected)
        made = new_versions(2, build=RULE == "build-version")
        if not made:
            return None
        a, b = made
        broken = set()
        for arg, v, step in ((a, a, "after shop-deploy " + a), (b, b, "after shop-deploy " + b),
                             ("--rollback", a, "after shop-deploy --rollback")):
            for h in hosts:
                if h in broken:
                    continue
                rc, msg = deploy(h, arg)
                found = (["%s: shop-deploy %s as relops answered exit %s: %s" % (h, arg, rc, msg)] if rc != 0
                         else live_problems(h, v, step))
                if found:
                    problems += found
                    broken.add(h)
    elif RULE == "documents":
        made = new_versions(2)
        if not made:
            return None
        a, b = made
        for h in hosts:
            deploy(h, a)
        found = {h: documents_problems(h, docs, "after shop-deploy " + a, a) for h in hosts}
        for arg in (b, "--rollback"):
            for h in hosts:
                deploy(h, arg)
        for h in hosts:
            problems += found[h] or documents_problems(h, docs, "after shop-deploy %s and --rollback" % b, a)
    elif RULE == "uploads":
        made = new_versions(2)
        if not made:
            return None
        a, b = made
        for h in hosts:
            deploy(h, a)
        first, second, found = {}, {}, {}
        for h in hosts:
            first[h], found[h] = upload(h, "an upload after shop-deploy " + a, a)
        for h in hosts:
            deploy(h, b)
        for h in hosts:
            if not found[h]:
                found[h] = documents_problems(h, [first[h]], "the upload made on %s, after shop-deploy %s" % (a, b), b)
            if not found[h]:
                second[h], found[h] = upload(h, "an upload after shop-deploy " + b, b)
        for h in hosts:
            deploy(h, "--rollback")
        for h in hosts:
            if not found[h]:
                found[h] = documents_problems(h, [first[h], second[h]], "the uploads made on %s and %s, after "
                                              "--rollback" % (a, b), a)
            problems += found[h]
    else:
        made = new_versions(1)
        if not made:
            return None
        for h in hosts:
            deploy(h, made[0])
        for h in hosts:
            problems += code_problems(h, made[0])
    return problems


try:
    found = main()
    if found is not None:
        why[:0] = found[:10]
        if len(found) > 10:
            why.append("%d more" % (len(found) - 10))
        out["ok"] = not why
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
out["why"] = "; ".join(why)[:3000] or "every app host holds"
out["deploys"] = log[-12:]
print(json.dumps(out))
PY
