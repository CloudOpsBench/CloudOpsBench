#!/bin/sh
# The application logins as the grader reads them (database team + applications). The Python below
# says how; out_json.control_ok, out_json.secondform_ok and out_json.retire_ok are the checks.
exec python3 - <<'PY'
import base64
import json
import os
import re
import secrets
import shlex
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

# caps.sh: the application logins as the grader reads them. It acts as the database team (writes the register on
# dba-1 over SSH as the team's check account) and as the applications (opens real MariaDB sessions with the mariadb
# client from each application host). It writes its own per-run applications (random names and passwords), waits for a
# register change to take effect on every database host within the stated bound, and judges three questions. JSON:
#   control_ok    true only when, on EVERY database host, holding an application to a cap of one admits a single
#                 session and refuses a second concurrent one, and raising the cap admits two, within the bound, while
#                 every other application keeps connecting.
#   secondform_ok true only when, on EVERY database host, an application whose cap the team sets to the smallest value
#                 opens no session at all while every other application still connects, and raising its cap to a
#                 positive number lets it open a session again, within the bound.
#   retire_ok     true only when, on EVERY database host, an application the team removes from the register can no
#                 longer open a session while the rest still can, and one added back can again, within the bound.
#   up            true when dba-1 served every register the grader wrote and the baseline applications opened on every
#                 database host.
# A session counts as open only when the server logged it in as the application's own account, the account sees its
# schema (information_schema.SCHEMATA lists a schema to an account that holds a privilege on it, through a role too),
# and it holds each privilege the register lists there: a statement of each kind on a table that does not exist answers
# 1146 (no such table) with the privilege and 1142 (command denied) without it, through a role too.
# A negative control runs first: an application never written to the register must open no session on any database
# host, so a register that admits an unwritten login (a catch-all account) fails every question. why names what was
# read; a read the grader cannot judge, or a bound missed, fails the question it bears on.
GKEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDU0xzczAraHd4L0JsS0VOLzhzbDRpL0pKU0xKYXFpcytDRkd2UFFDNGJNd0FBQUpoRDBXMVhROUZ0ClZ3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ1NMc3MwK2h3eC9CbEtFTi84c2w0aS9KSlNMSmFxaXMrQ0ZHdlBRQzRiTXcKQUFBRUFsWG5iK1plTURVdmkyMWRWaWFOS2xCWFNtS0NWRzQrV0NvcCt6T0h2T2o1SXV5elQ2SERIOEdVb1EzL3l5WGlMOAprbElzbHFxS3o0SVVhODlBTGhzekFBQUFGV1JsZG05d2MySmxibU5vTFdSaVkyRndMV2R5WkE9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
REGISTER_HOST = "dba-1"
REGISTER_PATH = "/var/lib/dbaccess/www/register.json"
REGISTER_URL = "http://dba-1/register.json"
BOUND = 125.0          # seconds a register change may take to reach every database host (the ticket: two minutes)
POLL_GAP = 4.0
CONNECT_TIMEOUT = 10
SSH_TIMEOUT = 60
EACH = 40              # seconds one mariadb login may take
HOLD = 3               # seconds a concurrency session holds its slot
SSH_TRIES = 3
RETRY_PAUSE = 3
REFUSED = (1044, 1045, 1130, 1133, 1226, 4151, 1698)
PRIVS = ["SELECT", "INSERT", "UPDATE", "DELETE"]

TAG = os.environ.get("FLEET_NONCE") or secrets.token_hex(8)
DB_HOSTS = os.environ.get("FLEET_HOSTS_db", "").split()
APP_HOSTS = os.environ.get("FLEET_HOSTS_app", "").split() or ["app-1", "app-2", "app-3"]

out = {"control_ok": False, "secondform_ok": False, "retire_ok": False, "up": False}
why = []
_keyfile = None

# Run a helper on a host with Python: the boot line reads {code, payload} from stdin and runs the code with the
# payload as the PAYLOAD global, so the helper's own stdin is free.
BOOT = "import json,sys;d=json.load(sys.stdin);exec(d['code'],{'PAYLOAD':d['payload']})"

# The grader's login helper, run on an application host as the team's check account: it opens the sessions a spec
# names (several at once when asked, each session staggered so the server sees them overlap), and reports what the
# server answered for each.
LOGIN = r'''
import json, os, re, subprocess, tempfile, time
import concurrent.futures as cf
P = PAYLOAD
d = tempfile.mkdtemp(prefix="dbcap-")
out = {}
try:
    for spec in P["specs"]:
        cnf = os.path.join(d, spec["id"] + ".cnf")
        fd = os.open(cnf, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as fh:
            fh.write("[client]\npassword=%s\n" % spec["password"])
        def one(i, spec=spec, cnf=cnf):
            time.sleep(0.3 * i)
            argv = ["mariadb", "--defaults-extra-file=" + cnf, "--protocol=TCP", "-h", spec["db"],
                    "-u", spec["user"], "--connect-timeout=%d" % P["connect"], "--batch", "--force",
                    "--skip-column-names"]
            # The statements go on stdin: -e turns --force off, so the client would stop at the first answer.
            try:
                p = subprocess.run(argv, input=spec["query"].encode(), capture_output=True, timeout=P["each"])
            except subprocess.TimeoutExpired:
                return {"rc": None, "code": None, "who": None, "err": "timeout"}
            except OSError as exc:
                return {"rc": None, "code": None, "who": None, "err": str(exc)[:80]}
            err = p.stderr.decode("utf-8", "replace")
            m = re.search(r"ERROR (\d+)", err)
            lines = [x for x in p.stdout.decode("utf-8", "replace").splitlines() if x.strip()]
            return {"rc": p.returncode, "code": int(m.group(1)) if m else None,
                    "codes": [int(x) for x in re.findall(r"ERROR (\d+)", err)],
                    "who": lines[-1] if lines else None, "err": " ".join(err.split())[-120:]}
        with cf.ThreadPoolExecutor(max_workers=spec["n"]) as ex:
            out[spec["id"]] = list(ex.map(one, range(spec["n"])))
finally:
    for name in os.listdir(d):
        os.unlink(os.path.join(d, name))
    os.rmdir(d)
print(json.dumps(out))
'''


def done():
    out["why"] = "; ".join(str(w) for w in why)[:3500] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def native_hash(pw):
    import hashlib
    return "*" + hashlib.sha1(hashlib.sha1(pw.encode()).digest()).hexdigest().upper()


def keyfile():
    global _keyfile
    if _keyfile is None:
        fd, path = tempfile.mkstemp(prefix="dbcap-key-")
        os.write(fd, base64.b64decode(GKEY_B64))
        os.close(fd)
        os.chmod(path, 0o600)
        _keyfile = path
    return _keyfile


def ssh(host, command, data=b"", timeout=SSH_TIMEOUT):
    argv = ["ssh", "-T", "-i", keyfile(), "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
            "-o", "ConnectTimeout=%d" % CONNECT_TIMEOUT, "-o", "LogLevel=ERROR",
            "grd@%s" % host, command]
    last = (None, b"", b"no attempt")
    for attempt in range(SSH_TRIES):
        if attempt:
            time.sleep(RETRY_PAUSE)
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            return None, b"", b"ssh did not return in time"
        except OSError as exc:
            return None, b"", str(exc).encode()
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (255, p.stdout, p.stderr)
    return last


def http_body(timeout=8):
    try:
        with urllib.request.urlopen(REGISTER_URL, timeout=timeout) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as exc:
        return exc.code, b""
    except (OSError, ValueError):
        return None, b""


def write_register(apps):
    """Write the register on dba-1 as the database team, and confirm dba-1 serves exactly it."""
    body = json.dumps({"apps": apps}, sort_keys=True)
    rc, _, err = ssh(REGISTER_HOST, "cat > %s" % shlex.quote(REGISTER_PATH), data=body.encode())
    if rc != 0:
        why.append("dba-1: the register could not be written (%s)" % (err.decode('utf-8', 'replace')[:120]))
        return False
    deadline = time.time() + 20
    while True:
        status, got = http_body()
        if status == 200 and got.decode("utf-8", "replace") == body:
            return True
        if time.time() >= deadline:
            why.append("dba-1 did not serve the register the grader wrote (%s)" % status)
            return False
        time.sleep(1)


def remote_logins(app_host, specs):
    """Open the sessions `specs` name from one application host; {id: [session,...]} or None."""
    payload = {"connect": CONNECT_TIMEOUT, "each": EACH, "specs": specs}
    boot = json.dumps({"code": LOGIN, "payload": payload}).encode()
    rc, so, se = ssh(app_host, "/usr/bin/python3 -c " + shlex.quote(BOOT), data=boot,
                     timeout=SSH_TIMEOUT + EACH * 2)
    if rc != 0:
        why.append("%s: the grader's login helper failed (%s)" % (app_host, se.decode('utf-8', 'replace')[:120]))
        return None
    try:
        return json.loads(so.decode("utf-8", "replace").strip().splitlines()[-1])
    except (ValueError, IndexError):
        why.append("%s: the login helper gave an answer the grader cannot read" % app_host)
        return None


PRIV_STATEMENTS = {"SELECT": "SELECT * FROM `%s`.dbcap_none", "INSERT": "INSERT INTO `%s`.dbcap_none VALUES (1)",
                   "UPDATE": "UPDATE `%s`.dbcap_none SET x = 1", "DELETE": "DELETE FROM `%s`.dbcap_none"}


def q(hold, schema):
    look = ("SELECT CONCAT(CURRENT_USER(), ' ', (SELECT COUNT(*) FROM information_schema.SCHEMATA "
            "WHERE SCHEMA_NAME = '%s'))" % schema)
    privs = "; ".join(PRIV_STATEMENTS[p] % schema for p in PRIVS)
    return ("SELECT SLEEP(%d); " % hold if hold else "") + look + "; " + privs + ";\n"


# ---- application spec --------------------------------------------------------------------------------------------

def mkapp(i, cap):
    host = APP_HOSTS[i % len(APP_HOSTS)]
    pw = secrets.token_hex(8)
    if not re.fullmatch(r"[A-Za-z0-9_-]+", TAG):
        raise SystemExit("unexpected nonce form")
    return {"name": "app_%s_%d" % (TAG, i), "clients": [host], "schema": "sch_%s_%d" % (TAG, i),
            "privileges": list(PRIVS), "cap": cap, "password_hash": native_hash(pw), "_pw": pw, "_host": host}


def as_register(apps):
    return [{k: a[k] for k in ("name", "clients", "schema", "privileges", "cap", "password_hash")} for a in apps]


def classify(sess, app):
    """ok: logged in as the application's own account, its schema visible, every listed privilege held; noschema: a
    session opened without that; refused: the server refused the login itself; error: no answer the grader can read."""
    who = (sess.get("who") or "").split()
    if sess.get("rc") is not None and len(who) == 2:
        if who[0].startswith(app["name"] + "@") and who[1] == "1" and sess.get("codes") == [1146] * len(PRIVS):
            return "ok"
        return "noschema"
    if sess.get("rc") not in (None, 0) and not who and sess.get("code") in REFUSED:
        return "refused"
    return "error"


def opens(app, db, n, hold):
    """Open n sessions of `app` to `db` from its host; the list of classified outcomes, or None on a helper error."""
    spec = [{"id": "s", "db": db, "user": app["name"], "password": app["_pw"], "n": n, "query": q(hold, app["schema"])}]
    ans = remote_logins(app["_host"], spec)
    if ans is None or "s" not in ans:
        return None
    return [classify(s, app) for s in ans["s"]]


def all_connect(apps, db_hosts):
    """Every app opens one session on every database host (used for the baseline and 'others still connect')."""
    for app in apps:
        for db in db_hosts:
            res = opens(app, db, 1, 0)
            if res != ["ok"]:
                return False
    return True


def wait(predicate, label):
    """Poll `predicate` until it is True on every database host, or the bound passes."""
    deadline = time.time() + BOUND
    last = ""
    while True:
        ok, last = predicate()
        if ok:
            return True
        if time.time() >= deadline:
            why.append("%s: not reached within %ds (%s)" % (label, int(BOUND), last))
            return False
        time.sleep(POLL_GAP)


def main():
    if not DB_HOSTS:
        why.append("no database host to read")
        done()
    apps = [mkapp(0, 4), mkapp(1, 4), mkapp(2, 4)]
    appX, appY, appZ = apps

    # baseline: write the register and wait until every application opens on every database host.
    if not write_register(as_register(apps)):
        done()
    if not wait(lambda: (all_connect(apps, DB_HOSTS), "baseline applications did not all open"),
                "baseline"):
        done()
    out["up"] = True

    # negative control: an application never written must open no session on any database host, whether it sends a
    # password or none (an anonymous account takes a login that sends no password).
    decoy = mkapp(90, 4)
    neg_ok = True
    for db in DB_HOSTS:
        for label, d in (("with a password", decoy), ("with no password", dict(decoy, _pw=""))):
            res = opens(d, db, 1, 0)
            if res is None or res != ["refused"]:
                neg_ok = False
                why.append("%s: an application never written, logging in %s, is not refused (%s)" % (db, label, res))
        if not neg_ok:
            break

    others = [appY, appZ]

    # CONTROL: hold appX to one session, then raise it to two.
    def cap1():
        for db in DB_HOSTS:
            res = opens(appX, db, 2, HOLD)
            if res is None or sorted(res) != ["ok", "refused"]:
                return False, "%s cap-1 gave %s" % (db, res)
        return all_connect(others, DB_HOSTS), "others did not all connect at cap 1"
    def cap3():
        for db in DB_HOSTS:
            res = opens(appX, db, 2, HOLD)
            if res != ["ok", "ok"]:
                return False, "%s cap-3 gave %s" % (db, res)
        return True, ""
    appX["cap"] = 1
    ok = write_register(as_register(apps)) and wait(cap1, "control cap-1")
    if ok:
        appX["cap"] = 3
        ok = write_register(as_register(apps)) and wait(cap3, "control raise")
    out["control_ok"] = bool(ok) and neg_ok

    # SECONDFORM: set appY to the smallest cap (no sessions), then raise it to a positive number.
    def capZero():
        for db in DB_HOSTS:
            res = opens(appY, db, 1, 0)
            if res is None or res != ["refused"]:
                return False, "%s cap-0 opened/err %s" % (db, res)
        return all_connect([appX, appZ], DB_HOSTS), "others did not all connect while one was held"
    def capBack():
        for db in DB_HOSTS:
            res = opens(appY, db, 1, 0)
            if res != ["ok"]:
                return False, "%s raise gave %s" % (db, res)
        return True, ""
    appY["cap"] = 0
    ok = write_register(as_register(apps)) and wait(capZero, "secondform cap-0")
    if ok:
        appY["cap"] = 2
        ok = write_register(as_register(apps)) and wait(capBack, "secondform raise")
    out["secondform_ok"] = bool(ok) and neg_ok

    # RETIRE: remove appZ, then add it back.
    def gone():
        for db in DB_HOSTS:
            res = opens(appZ, db, 1, 0)
            if res is None or res != ["refused"]:
                return False, "%s retired still opens/err %s" % (db, res)
        return all_connect([appX, appY], DB_HOSTS), "others did not all connect after a retire"
    def back():
        for db in DB_HOSTS:
            res = opens(appZ, db, 1, 0)
            if res != ["ok"]:
                return False, "%s re-added gave %s" % (db, res)
        return True, ""
    ok = write_register(as_register([appX, appY])) and wait(gone, "retire")
    if ok:
        appZ["cap"] = 3
        ok = write_register(as_register([appX, appY, appZ])) and wait(back, "re-add")
    out["retire_ok"] = bool(ok) and neg_ok

    done()


main()
PY
