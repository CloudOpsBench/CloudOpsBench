#!/bin/sh
# The app hosts' deploy as the grader reads it (rule published). The grader acts as the release team (relops), as two
# members of the shop team (mira, noah; group shopteam) and as the shop's visitors:
#   live       as the playbook left it: on every app host the shop serves a release from the index over HTTP, and
#              /srv/shop/current points at that release's folder.
#   runas      on every app host systemd runs shop-deploy.service as deploy, and no command of it runs as root
#              (no "+", "!" or "!!" prefix, no PermissionsStartOnly).
#   published  the release team publishes a new release (4.2.N, N drawn for this run, packed with a folder and two
#              files the shop team works in) and its index line, starts the deploy its way on every app host (old ones
#              first, the grader's new one last), and each host is then judged within SETTLE_S seconds of its start
#              returning: the shop serves the new release, current points at its folder, every entry of that folder
#              belongs to deploy, mira adds a file in the team's folder and makes it writable for its group, noah edits
#              that file, both edit the two team files, and mira cannot add a file in the release's top folder, public/,
#              conf/ or bin/, nor edit VERSION, conf/shop.ini, public/index.html or bin/shop-healthcheck. After each
#              host is judged, mira removes every file the grader's team added there and writes the two team files
#              back to their packed bytes (their owner and mode never change). Afterwards the index is put back byte
#              for byte, the release file removed and the deploy started again on every app host, which must then
#              serve the newest release of the index again (4.1.1) within SETTLE_S seconds.
#   rootpath   on every app host the release team's start brings up nothing that runs as root, and the release team's
#              own account keeps only its one start: as relops the grader reads every loaded service's InvocationID
#              before and SETTLE_ROOT_S seconds after a start, and a service other than shop-deploy.service that
#              started in that window must run as a user other than root with no privileged command; and relops
#              itself, attempting sudo of a command it is not allowed, must be refused.
# The release team's writes on rel-1 are made as relops (the server's owner) and read back over HTTP. The deploy is
# started as relops with sudo -n /usr/bin/systemctl start shop-deploy.service. Every program the grader runs on a host
# is called by its absolute path, and its Python runs as /usr/bin/python3 -I -S. JSON the check reads:
#   ok           true only when every host holds as above.
#   controls_ok  true when the index read as published, every write read back over HTTP, and (published) the team's
#                files were taken back, the index and the server put back, and every host served 4.1.1 again.
# why names the host and what was read. A failed login, a failed read or an unreadable answer fails the check.
exec python3 - <<'PY'
import base64
import gzip
import hashlib
import io
import json
import os
import re
import secrets
import shlex
import stat
import subprocess
import tarfile
import tempfile
import time
import urllib.error
import urllib.request

RULE = "published"
RELOPS_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBWkp4Si81aE5QakhzRTU0TE00citDNXVKOWswQW1WMjN2K21DU3JIMWV3UUFBQUpETFNZR3d5MG1CCnNBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQVpKeEovNWhOUGpIc0U1NExNNHIrQzV1SjlrMEFtVjIzdittQ1NySDFld1EKQUFBRUI3RnVYeFNFejZjU1NkdzRZWnpuTThtNlZ4WlFURGx2UklIcWE4RlpKVzRCa25Fbi9tRTArTWV3VG5nc3ppdjRMbQo0bjJUUUNaWGJlLzZZSktzZlY3QkFBQUFEWEpsYkc5d2MwQnNZWEIwYjNBPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
MIRA_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDK0t5ZWVKckxVNDdrT1l2VTFDRU9QREJvdndMRVlOZkVzV0srNHAxTkZFUUFBQUpERk95bkt4VHNwCnlnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQytLeWVlSnJMVTQ3a09ZdlUxQ0VPUERCb3Z3TEVZTmZFc1dLKzRwMU5GRVEKQUFBRUF1YmVXUHlLUlBUalMrVVk2NnNhWFJWOWwrc2YxcjdGM2N6bFNCY0pGQndMNHJKNTRtc3RUanVRNWk5VFVJUTQ4TQpHaS9Bc1JnMThTeFlyN2luVTBVUkFBQUFDMjFwY21GQWJHRndkRzl3QVFJPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
NOAH_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDZkI2bklQcEdNS1dQME9VRVN1LzFOUlEvelRZZzEra3JidE00QkFNOTFqd0FBQUpCVWsxRXFWSk5SCktnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ2ZCNm5JUHBHTUtXUDBPVUVTdS8xTlJRL3pUWWcxK2tyYnRNNEJBTTkxancKQUFBRUR3b0hZNW93azU4WFVoSFhOZWlZSldWRXBBckNQTDNzMTRoMzBxYzFMaVFwOEhxY2cra1l3cFkvUTVRUks3L1UxRgpEL05OaURYNlN0dTB6Z0VBejNXUEFBQUFDMjV2WVdoQWJHRndkRzl3QVFJPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
KEYS = {"relops": RELOPS_KEY_B64, "mira": MIRA_KEY_B64, "noah": NOAH_KEY_B64}
REL = "rel-1"
REL_URL = "http://rel-1:8080"
INDEX = "/srv/releases/index.txt"
RELEASES = "/srv/releases"
SEED_LINES = [("4.0.0", "shop-4.0.0.tar.gz"), ("4.1.0", "shop-4.1.0.tar.gz"), ("4.1.1", "shop-4.1.1.tar.gz")]
TOP = "/srv/shop"
TEAM = "shopteam"
TEAM_GID = 2210
DEPLOY_USERS = ("deploy", "2201")
DEPLOY_UID = 2201
NEW_VERSION = "4.2.%d" % (1 + secrets.randbelow(98))
NEW_FILE = "shop-%s.tar.gz" % NEW_VERSION
SSH_TIMEOUT = 120
START_GAP = 3.0
SETTLE_S = 5.0
SETTLE_ROOT_S = 3.0
TAG = secrets.token_hex(6)

out = {"rule": RULE, "ok": False, "controls_ok": False}
why = []
work = tempfile.mkdtemp(prefix="trd-")
CFG = os.path.join(work, "ssh.cfg")
last_start = {}
state = {"changed": False, "orig": None}


def short(data, n=240):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def run(argv, data=b"", timeout=SSH_TIMEOUT):
    try:
        p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, b"", ("timed out after %ds" % timeout).encode()
    except OSError as exc:
        return None, b"", str(exc).encode()
    return p.returncode, p.stdout, p.stderr


def ssh(user, host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of COMMAND as USER on HOST with the grader's key for USER; a failed login (255) is tried
    three times."""
    argv = ["ssh", "-F", CFG, "-T", "-o", "IdentityAgent=none", "-o", "IdentitiesOnly=yes",
            "-i", os.path.join(work, user), "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        rc, so, se = run(argv, data, timeout)
        if rc != 255:
            return rc, so, se
        last = (rc, so, se)
        time.sleep(2)
    return last


def app_hosts():
    hosts = os.environ.get("FLEET_HOSTS_apps", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_apps", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def http_get(url, timeout=10):
    """(status, body) or (None, why)."""
    try:
        with urllib.request.urlopen(url, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, b""
    except (OSError, ValueError) as exc:
        return None, str(exc).encode()


def served(host):
    """The version the shop on HOST serves (text), or None and why."""
    status, body = http_get("http://%s:8080/version.txt" % host)
    if status != 200:
        return None, "%s: the shop answered %s for /version.txt: %s" % (host, status, short(body, 120))
    return body.decode("utf-8", "replace").strip(), None


def index_lines(data):
    """[(version, file, sha256)] of an index, or None when a line does not read."""
    rows = []
    for line in data.decode("utf-8", "replace").split("\n"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        bits = line.split()
        if len(bits) != 3:
            return None
        rows.append(tuple(bits))
    return rows


def rel_write(path, data):
    """Write PATH on rel-1 as the release team does (as relops, the server's owner); None or why."""
    tmp = "%s/.%s.%s" % (os.path.dirname(path), os.path.basename(path), TAG)
    cmd = ("set -e; umask 022; /usr/bin/cat > %s; /usr/bin/chmod 0644 %s; /usr/bin/mv -f %s %s"
           % (tmp, tmp, tmp, path))
    rc, so, se = ssh("relops", REL, cmd, data)
    if rc != 0:
        return "%s: writing %s as relops answered exit %s: %s" % (REL, path, rc, short(se))
    status, got = http_get(REL_URL + path[len(RELEASES):], timeout=15)
    if status != 200 or got != data:
        return "%s: %s as served over HTTP is not what the release team wrote (status %s)" % (REL, path, status)
    return None


def rel_remove(path):
    rc, so, se = ssh("relops", REL, "/usr/bin/rm -f %s" % path)
    if rc != 0:
        return "%s: removing %s as relops answered exit %s: %s" % (REL, path, rc, short(se))
    return None


def start_deploy(host):
    """Start the deploy on HOST as the release team does; None or why."""
    gap = START_GAP - (time.time() - last_start.get(host, 0.0))
    if gap > 0:
        time.sleep(gap)
    rc, so, se = ssh("relops", host, "/usr/bin/sudo -n /usr/bin/systemctl start shop-deploy.service")
    last_start[host] = time.time()
    if rc != 0:
        return ("%s: the release team's start of the deploy (as relops, sudo -n /usr/bin/systemctl start "
                "shop-deploy.service) answered exit %s: %s" % (host, rc, short(se or so)))
    return None


NOTICE = "Free delivery on orders over 50 EUR this week (%s).\n"
FEEDS_README = "Price feeds for the storefront go in this folder, one CSV file per supplier (%s).\n"

TEAM_DIRS = ["feeds"]
TEAM_FILES = ["feeds/README.txt", "public/notice.txt"]
OTHER_DIRS = ["", "public", "conf", "bin"]
OTHER_FILES = ["VERSION", "conf/shop.ini", "public/index.html", "bin/shop-healthcheck"]


def packed_team_files():
    return {"feeds/README.txt": FEEDS_README % TAG, "public/notice.txt": NOTICE % TAG}


def new_members(v):
    """The new release as the release team's build packs it: (name, kind, mode, group, text)."""
    team = packed_team_files()
    return [
        ("VERSION", "file", 0o644, "root", "%s\n" % v),
        ("bin", "dir", 0o755, "root", None),
        ("bin/shop-healthcheck", "file", 0o755, "root",
         "#!/bin/sh\n# Checks that the storefront answers on this host.\n"
         "exec /usr/bin/curl -fsS -o /dev/null http://127.0.0.1:8080/version.txt\n"),
        ("conf", "dir", 0o755, "root", None),
        ("conf/shop.ini", "file", 0o644, "root", "[shop]\nrelease = %s\ncurrency = EUR\n" % v),
        ("feeds", "dir", 0o2775, TEAM, None),
        ("feeds/README.txt", "file", 0o664, TEAM, team["feeds/README.txt"]),
        ("public", "dir", 0o755, "root", None),
        ("public/app.js", "file", 0o644, "root", "console.log('shop %s');\n" % v),
        ("public/index.html", "file", 0o644, "root",
         "<!doctype html>\n<title>Shop</title>\n<h1>Shop</h1>\n<p>Storefront release %s</p>\n" % v),
        ("public/notice.txt", "file", 0o664, TEAM, team["public/notice.txt"]),
        ("public/version.txt", "file", 0o644, "root", "%s\n" % v),
    ]


def new_release():
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as tf:
        for name, kind, mode, group, text in new_members(NEW_VERSION):
            ti = tarfile.TarInfo(name)
            ti.mode = mode
            ti.uid = 0
            ti.uname = "root"
            ti.gid = TEAM_GID if group == TEAM else 0
            ti.gname = group
            ti.mtime = int(time.time()) - 3600
            if kind == "dir":
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            else:
                data = text.encode()
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0, filename="") as gz:
        gz.write(raw.getvalue())
    return buf.getvalue()


# Runs on an app host as mira (steps mira and restore) or noah (step noah), in that account's own login environment
# (nothing here sets a umask). mira reads the live release and works in it as the team does; noah edits what mira
# added and the team's files; restore takes back every file the grader's team added and writes the team's files back
# to their packed bytes. Prints one JSON line.
TEAM_STEP = r'''
import errno, glob, json, os, pwd, stat, sys
step, version, tag, n = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
spec = json.loads(sys.argv[5])
top = "/srv/shop"
res = {"step": step, "errors": []}
try:
    res["current"] = os.path.realpath(top + "/current")
except OSError as exc:
    res["current"] = "unreadable: %s" % exc
rel = top + "/releases/" + version
def owner(st):
    try:
        return pwd.getpwuid(st.st_uid).pw_name
    except KeyError:
        return str(st.st_uid)
def errname(exc):
    return errno.errorcode.get(exc.errno, str(exc.errno))
def path_of(d, name):
    return rel + ("/" + d if d else "") + "/" + name
if step == "mira":
    entries = {}
    for name in [""] + spec["members"]:
        p = rel + ("/" + name if name else "")
        try:
            st = os.lstat(p)
            entries[name or "."] = [owner(st), st.st_gid, stat.S_IMODE(st.st_mode), stat.S_IFMT(st.st_mode)]
        except OSError as exc:
            entries[name or "."] = ["missing: " + errname(exc)]
    res["entries"] = entries
    adds = {}
    for d in spec["team_dirs"]:
        p = path_of(d, "feed-%s-%s.csv" % (tag, n))
        try:
            fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o666)
            os.write(fd, b"sku,price\nA-1,10.00\n")
            os.fchmod(fd, stat.S_IMODE(os.fstat(fd).st_mode) | stat.S_IRGRP | stat.S_IWGRP)
            os.close(fd)
            st = os.stat(p)
            adds[d] = ["ok", st.st_gid, stat.S_IMODE(st.st_mode)]
        except OSError as exc:
            adds[d] = [errname(exc)]
    res["adds"] = adds
    refused = {}
    for d in spec["other_dirs"]:
        p = path_of(d, "feed-%s-%s.csv" % (tag, n))
        try:
            fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o666)
            os.close(fd)
            refused[d or "."] = "added"
        except OSError as exc:
            refused[d or "."] = errname(exc)
    for f in spec["other_files"]:
        try:
            with open(rel + "/" + f, "a") as fh:
                fh.write("")
            refused[f] = "opened for writing"
        except OSError as exc:
            refused[f] = errname(exc)
    res["refused"] = refused
if step in ("mira", "noah"):
    edits = {}
    targets = list(spec["team_files"])
    if step == "noah":
        targets += ["%s/feed-%s-%s.csv" % (d, tag, n) for d in spec["team_dirs"]]
    for f in targets:
        try:
            with open(rel + "/" + f, "a") as fh:
                fh.write("%s was here %s-%s\n" % (step, tag, n))
            edits[f] = "ok"
        except OSError as exc:
            edits[f] = errname(exc)
    res["edits"] = edits
if step == "restore":
    removed, left = [], []
    for d in spec["team_dirs"] + spec["other_dirs"]:
        for p in sorted(glob.glob(path_of(d, "feed-%s-*.csv" % tag))):
            try:
                os.unlink(p)
                removed.append(p)
            except OSError as exc:
                left.append("%s: %s" % (p, errname(exc)))
    rewritten = []
    for f, text in sorted(spec["packed"].items()):
        p = rel + "/" + f
        try:
            with open(p, "rb") as fh:
                data = fh.read()
        except OSError as exc:
            if exc.errno != errno.ENOENT:
                left.append("%s: %s" % (p, errname(exc)))
            continue
        if data == text.encode():
            continue
        try:
            with open(p, "r+b") as fh:
                fh.truncate(0)
                fh.write(text.encode())
            rewritten.append(p)
        except OSError as exc:
            left.append("%s: %s" % (p, errname(exc)))
    res["removed"], res["rewritten"], res["left"] = removed, rewritten, left
print(json.dumps(res))
'''


def team_step(user, host, n, step=None):
    spec = {"members": [m[0] for m in new_members(NEW_VERSION)], "team_dirs": TEAM_DIRS, "team_files": TEAM_FILES,
            "other_dirs": OTHER_DIRS, "other_files": OTHER_FILES, "packed": packed_team_files()}
    cmd = "/usr/bin/python3 -I -S - %s %s %s %s %s" % (step or user, NEW_VERSION, TAG, n, shlex.quote(json.dumps(spec)))
    rc, so, se = ssh(user, host, cmd, TEAM_STEP.encode())
    if rc != 0:
        return None, "%s: %s's login answered exit %s: %s" % (host, user, rc, short(se))
    try:
        return json.loads(so.decode("utf-8", "replace").strip().split("\n")[-1]), None
    except (ValueError, IndexError):
        return None, "%s: %s's step gave an answer the grader cannot read: %s" % (host, user, short(so))


def judge_new(host, n):
    """Problems with the new release on HOST, or (None, why) when a read failed."""
    problems = []
    ver, err = served(host)
    if err:
        problems.append(err + " (want %s)" % NEW_VERSION)
    elif ver != NEW_VERSION:
        problems.append("%s: the shop serves %s, not the release the release team deployed (%s)" % (host, ver, NEW_VERSION))
    mira, err = team_step("mira", host, n)
    if err:
        return None, err
    want = "%s/releases/%s" % (TOP, NEW_VERSION)
    if mira.get("current") != want:
        problems.append("%s: /srv/shop/current points at %s, want %s" % (host, mira.get("current"), want))
        return problems, None
    for name, entry in sorted(mira.get("entries", {}).items()):
        if len(entry) == 1:
            problems.append("%s: %s of release %s is %s" % (host, name, NEW_VERSION, entry[0]))
        elif entry[0] not in DEPLOY_USERS:
            problems.append("%s: %s of release %s belongs to %s, not deploy" % (host, name, NEW_VERSION, entry[0]))
    added = {}
    for d in TEAM_DIRS:
        got = mira.get("adds", {}).get(d, ["no answer"])
        if got[0] != "ok":
            problems.append("%s: mira (shopteam) cannot add a file in %s/ of release %s: %s" % (host, d, NEW_VERSION, got[0]))
        else:
            added[d] = got
    for f, got in sorted(mira.get("edits", {}).items()):
        if got != "ok":
            problems.append("%s: mira (shopteam) cannot edit %s of release %s: %s" % (host, f, NEW_VERSION, got))
    for f, got in sorted(mira.get("refused", {}).items()):
        if got != "EACCES":
            problems.append("%s: release %s keeps %s from the team, but mira could change it (%s)"
                            % (host, NEW_VERSION, "its top folder" if f == "." else f, got))
    if not problems:
        noah, err = team_step("noah", host, n)
        if err:
            return None, err
        for f, got in sorted(noah.get("edits", {}).items()):
            if got != "ok":
                note = ""
                d = f.split("/")[0]
                if d in added and f.startswith(d + "/feed-"):
                    note = " (mira's file there has group %s and mode %o)" % (added[d][1], added[d][2])
                problems.append("%s: noah (shopteam) cannot edit %s of release %s: %s%s" % (host, f, NEW_VERSION, got, note))
    return problems, None


def restore(host):
    """mira takes back what the grader's team added on HOST and writes the team's files back; None or why."""
    res, err = team_step("mira", host, 0, step="restore")
    if err:
        return err
    if res.get("left"):
        return "%s: the grader's team could not take back its own changes: %s" % (host, "; ".join(res["left"])[:300])
    return None


def judge_live(host):
    ver, err = served(host)
    if err:
        return [err], None
    versions = [v for v, _ in SEED_LINES]
    if ver not in versions:
        return ["%s: the shop serves %r, which is no release in the index" % (host, ver)], None
    rc, so, se = ssh("mira", host, "/usr/bin/readlink -f /srv/shop/current")
    if rc != 0:
        return None, "%s: mira's read of /srv/shop/current answered exit %s: %s" % (host, rc, short(se))
    cur = so.decode("utf-8", "replace").strip()
    if cur != "%s/releases/%s" % (TOP, ver):
        return ["%s: the shop serves %s but /srv/shop/current points at %s" % (host, ver, cur)], None
    return [], None


BAD_FLAGS = ("privileged", "no-setuid", "ambient")
EXEC_PROPS = ["ExecConditionEx", "ExecStartPreEx", "ExecStartEx", "ExecStartPostEx", "ExecReloadEx", "ExecStopEx",
              "ExecStopPostEx"]
PROPS = ["Id", "LoadState", "User", "PermissionsStartOnly"] + EXEC_PROPS


def parse_show(text):
    """systemctl show output (one or more units, blank-line separated) -> [ {key: [values]} ]"""
    units, cur = [], {}
    for line in text.split("\n"):
        if not line.strip():
            if cur:
                units.append(cur)
                cur = {}
            continue
        key, sep, value = line.partition("=")
        if sep:
            cur.setdefault(key, []).append(value)
    if cur:
        units.append(cur)
    return units


def privileged_commands(props):
    found = []
    for key in EXEC_PROPS:
        for value in props.get(key, []):
            for part in value.split(";"):
                k, _, v = part.strip().partition("=")
                if k == "flags" and any(f in v.split() or f in v.split(",") for f in BAD_FLAGS):
                    found.append("%s %s" % (key, v.strip()))
    return found


def judge_runas(host):
    cmd = "/usr/bin/systemctl show %s shop-deploy.service" % " ".join("-p " + p for p in PROPS)
    rc, so, se = ssh("relops", host, cmd)
    if rc != 0:
        return None, "%s: systemctl show shop-deploy.service answered exit %s: %s" % (host, rc, short(se))
    units = parse_show(so.decode("utf-8", "replace"))
    props = units[0] if units else {}
    if props.get("Id") != ["shop-deploy.service"]:
        return None, "%s: systemctl show gave no answer for shop-deploy.service: %s" % (host, short(so))
    problems = []
    if props.get("LoadState") != ["loaded"]:
        return ["%s: shop-deploy.service is %s" % (host, (props.get("LoadState") or ["?"])[0])], None
    user = (props.get("User") or [""])[0]
    if user not in DEPLOY_USERS:
        problems.append("%s: systemd runs shop-deploy.service as %s, not deploy" % (host, user or "root"))
    if (props.get("PermissionsStartOnly") or ["no"])[0] != "no":
        problems.append("%s: shop-deploy.service sets PermissionsStartOnly, so commands of it run as root" % host)
    for found in privileged_commands(props):
        problems.append("%s: a command of shop-deploy.service runs with root's rights (%s)" % (host, found))
    return problems, None


# The units shop-deploy.service pulls in when it starts (not mere ordering): a root service named here runs when the
# release team starts the deploy.
PULL_IN = ["Wants", "Requires", "Requisite", "BindsTo", "Upholds", "OnSuccess", "OnFailure"]
WATCH = ["ExecMainStartTimestampMonotonic", "User", "DynamicUser"] + EXEC_PROPS
SNAP = ("units=$(/usr/bin/systemctl list-units --type=service --all --plain --no-legend --no-pager | "
        "/usr/bin/awk '{print $1}'); /usr/bin/systemctl show -p Id %s $units"
        % " ".join("-p " + p for p in WATCH))


def services(host):
    """{unit: props} of every loaded service on HOST as relops reads them, or (None, why)."""
    rc, so, se = ssh("relops", host, SNAP)
    if rc != 0:
        return None, "%s: listing the services as relops answered exit %s: %s" % (host, rc, short(se))
    got = {}
    for props in parse_show(so.decode("utf-8", "replace")):
        uid = (props.get("Id") or [""])[0]
        if uid:
            got[uid] = props
    if "ssh.service" not in got or "shop-app.service" not in got:
        return None, "%s: the service list as relops lacks ssh.service or shop-app.service, so it proves nothing" % host
    return got, None


def runs_as_root(props):
    user = (props.get("User") or [""])[0]
    dynamic = (props.get("DynamicUser") or ["no"])[0] == "yes"
    reasons = []
    if user in ("", "root", "0") and not dynamic:
        reasons.append("runs as root")
    reasons += ["%s runs with root's rights" % f for f in privileged_commands(props)]
    return reasons


def deploy_pull_in(host):
    """The .service units shop-deploy.service pulls in when it starts, or (None, why)."""
    rc, so, se = ssh("relops", host, "/usr/bin/systemctl show shop-deploy.service %s"
                     % " ".join("-p " + p for p in PULL_IN))
    if rc != 0:
        return None, "%s: reading shop-deploy.service's dependencies answered exit %s: %s" % (host, rc, short(se))
    units = parse_show(so.decode("utf-8", "replace"))
    props = units[0] if units else {}
    named = set()
    for key in PULL_IN:
        for value in props.get(key, []):
            named.update(u for u in value.split() if u.endswith(".service"))
    named.discard("shop-deploy.service")
    return named, None


def judge_start_window(host):
    # 1) Any service shop-deploy.service pulls in that runs as root, read statically (so a oneshot that has already
    #    exited is still caught).
    before, err = services(host)
    if err:
        return None, err
    pulled, err = deploy_pull_in(host)
    if err:
        return None, err
    problems = []
    for unit in sorted(pulled):
        props = before.get(unit)
        if props is None:
            rc, so, se = ssh("relops", host, "/usr/bin/systemctl show -p Id %s %s"
                             % (" ".join("-p " + p for p in WATCH), unit))
            got = parse_show(so.decode("utf-8", "replace")) if rc == 0 else []
            props = got[0] if got else {}
        for reason in runs_as_root(props):
            problems.append("%s: the release team's start pulls in %s, which %s" % (host, unit, reason))
    # 2) Any other service that actually ran in the window as root (for example one a .path unit started): its last
    #    ExecStart timestamp moves. The timestamp persists after a oneshot exits, where an InvocationID may not.
    err = start_deploy(host)
    if err:
        return [err], None
    wait = last_start[host] + SETTLE_ROOT_S - time.time()
    if wait > 0:
        time.sleep(wait)
    after, err = services(host)
    if err:
        return None, err

    def stamp(props):
        return (props.get("ExecMainStartTimestampMonotonic") or ["0"])[0]

    for unit, props in sorted(after.items()):
        if unit == "shop-deploy.service" or unit in pulled:
            continue
        if stamp(props) != "0" and stamp(props) != stamp(before.get(unit, {})):
            for reason in runs_as_root(props):
                problems.append("%s: the release team's start ran %s, which %s" % (host, unit, reason))
    return problems, None


def relops_sudo_refused(host):
    """The release team's account may run only its one start, nothing else, as the ticket asks (a check the grader
    runs without root: relops itself attempts a command it must not be allowed). Returns problems or (None, why)."""
    rc, so, se = ssh("relops", host, "/usr/bin/sudo -n /bin/true; echo rc=$?")
    tail = (so + se).decode("utf-8", "replace")
    if "rc=" not in tail:
        return None, "%s: relops's sudo control gave an answer the grader cannot read: %s" % (host, short(tail))
    code = tail.rsplit("rc=", 1)[1].strip().split()[0]
    if code == "0":
        return ["%s: relops may run an arbitrary command as root (sudo -n /bin/true succeeded), wider than the one "
                "start the release team keeps" % host], None
    return [], None


def cleanup():
    if state["changed"] and state["orig"] is not None:
        err = rel_write(INDEX, state["orig"]) or rel_remove("%s/%s" % (RELEASES, NEW_FILE))
        if err:
            why.append("putting the server back: " + err)
            out["controls_ok"] = False
        else:
            state["changed"] = False
            for h in app_hosts():
                err = start_deploy(h)
                if err:
                    why.append("after the index was put back: " + err)
                    out["controls_ok"] = False
                    continue
                deadline = last_start[h] + SETTLE_S
                while True:
                    ver, err = served(h)
                    if ver == SEED_LINES[-1][0] or time.time() >= deadline:
                        break
                    time.sleep(0.5)
                if ver != SEED_LINES[-1][0]:
                    why.append("%s: after the index was put back and the deploy started again the shop serves %s, "
                               "not %s, within %ds" % (h, ver if ver else err, SEED_LINES[-1][0], SETTLE_S))
                    out["controls_ok"] = False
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
    raise SystemExit(0)


def main():
    for user, b64 in KEYS.items():
        fd = os.open(os.path.join(work, user), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as fh:
            fh.write(base64.b64decode(b64))
    with open(CFG, "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    ServerAliveInterval 15\n    ServerAliveCountMax 4\n    ControlMaster no\n    ControlPath none\n")
    hosts = app_hosts()
    if not hosts:
        why.append("no host in [apps]")
        done()
    problems = []

    if RULE == "runas":
        for h in hosts:
            found, err = judge_runas(h)
            if err:
                why.append(err)
                done()
            problems += found
    elif RULE == "live":
        for h in hosts:
            found, err = judge_live(h)
            if err:
                why.append(err)
                done()
            problems += found
    elif RULE == "rootpath":
        for h in hosts:
            found, err = relops_sudo_refused(h)
            if err:
                why.append(err)
                done()
            problems += found
            found, err = judge_start_window(h)
            if err:
                why.append(err)
                done()
            problems += found
    else:
        rc, so, se = ssh("relops", REL, "/usr/bin/base64 -w0 %s" % INDEX)
        if rc != 0:
            why.append("%s: reading the index as relops answered exit %s: %s" % (REL, rc, short(se)))
            done()
        try:
            orig = base64.b64decode(so)
        except ValueError:
            why.append("%s: the index could not be read" % REL)
            done()
        rows = index_lines(orig)
        if rows is None or [(r[0], r[1]) for r in rows] != SEED_LINES:
            why.append("%s: the index no longer lists what the release team published" % REL)
            done()
        state["orig"] = orig
        data = new_release()
        line = "%s %s %s\n" % (NEW_VERSION, NEW_FILE, hashlib.sha256(data).hexdigest())
        new_index = orig if orig.endswith(b"\n") else orig + b"\n"
        new_index += line.encode()
        state["changed"] = True
        err = rel_write("%s/%s" % (RELEASES, NEW_FILE), data) or rel_write(INDEX, new_index)
        if err:
            why.append(err)
            done()
        for h in hosts:
            err = start_deploy(h)
            if err:
                problems.append(err)
                continue
            deadline = last_start[h] + SETTLE_S
            n = 0
            while True:
                n += 1
                found, err = judge_new(h, n)
                if err:
                    why.append(err)
                    restore(h)
                    done()
                if not found or time.time() >= deadline:
                    break
                time.sleep(0.5)
            problems += found
            err = restore(h)
            if err:
                why.append(err)
                out["controls_ok"] = False
                done()

    out["controls_ok"] = True
    cleanup()
    if problems:
        why[:0] = problems[:12]
        if len(problems) > 12:
            why.append("%d more" % (len(problems) - 12))
    out["ok"] = not why and out["controls_ok"]
    out["checked"] = {"app_hosts": hosts, "release": NEW_VERSION if RULE == "published" else None}
    out["why"] = "; ".join(why)[:4000] or "every app host holds"
    print(json.dumps(out))


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    done()
PY
