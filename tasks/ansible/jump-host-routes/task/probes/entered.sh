#!/bin/sh
# The jump routes as the grader reads them (rule entered). The grader acts as the infra team and as a staff member:
#   listed   every host on the CMDB's list answers by its name, typed as listed, from every admin host as the playbook
#            left it; then the infra team moves reports.corp.example to db-1 and removes warehouse.corp.example, starts
#            the sync its way, and reports must answer from db-1 and warehouse must reach no database host, while the
#            others still answer.
#   added    the infra team enters three new names for the database hosts (DB-9.CORP.EXAMPLE, Db-19.Corp.Example and
#            db-29.corp.example) and starts the sync its way; staff type each name in small letters (db-9.corp.example,
#            db-19.corp.example, db-29.corp.example), and a listed host must still answer.
#   entered  the same three entries; staff type each name exactly as the CMDB lists it, and a listed host must still
#            answer.
# The infra team's change is written into the export on cmdb-1 as infraops, and the sync is started on every host in
# [admin] (old ones first, the grader's new one last) as infraops with sudo -n /usr/bin/systemctl start
# jump-routes-sync.service. Each admin host is then judged within SETTLE_S seconds: its round is read again every
# half second until it holds or the time is up, and the last reading counts. Staff are alice, logged in to each admin
# host with her laptop key and agent forwarding, running /usr/bin/ssh <name>. A route counts only when the answer holds
# a token the grader wrote moments before into the target's /tmp over its own route (alice through bastion-1), the
# target's host name and the bastion's address as the client; a forged answer would have to read that token on the
# target. Every program the grader runs on a host is called by its absolute path. Afterwards the export is put back
# byte for byte and the sync started again on every admin host, so nothing of the grader's change stays. JSON the check
# reads:
#   ok           true only when every route answered as above on every admin host.
#   up           true when cmdb-1, both database hosts (over the grader's own route) and every admin host answered.
#   controls_ok  true when the tokens were written and read back over the grader's own route, the export on cmdb-1
#                read back over HTTP as the grader wrote it, and the export was put back.
# why names the host and what was read. A failed login, a failed read or an unreadable answer fails the check.
exec python3 - <<'PY'
import base64
import json
import os
import secrets
import shlex
import socket
import subprocess
import tempfile
import time
import urllib.request

RULE = "entered"
ALICE_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCOWJlNjVZdW5nc1orOHlRZlIrMkNhZC9vM1Q0RFRRalFWVno1elVibDVXQUFBQUpCaE1yV3BZVEsxCnFRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQjliZTY1WXVuZ3NaKzh5UWZSKzJDYWQvbzNUNERUUWpRVlZ6NXpVYmw1V0EKQUFBRUFlTUlZV3dGMlRxN0x2RzNqRVNTN3YzOUlsb1ZUZ0pzcUZZRFB4REdxVFEzMXQ3cmxpNmVDeG43ekpCOUg3WUpwMworamRQZ05OQ05CVlhQbk5SdVhsWUFBQUFER0ZzYVdObFFHeGhjSFJ2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
INFRA_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCZGVhN3lBRGgyRXgwWjBCdTRsaXdFb2xockxmL0k1QmM3Q01yRDIySXl3QUFBQUpqSHRObGF4N1RaCldnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQmRlYTd5QURoMkV4MFowQnU0bGl3RW9saHJMZi9JNUJjN0NNckQyMkl5d0EKQUFBRUJ4MWpyNGNFcTIvSlg5ZnBtV0N5akoxeVYvWFJQRGUrOTQydGxSRjJvOEpsMTVydklBT0hZVEhSblFHN2lXTEFTaQpXR3N0Lzhqa0Z6c0l5c1BiWWpMQUFBQUFEbWx1Wm5KaGIzQnpRR2x1Wm5KaEFRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
CMDB_HOST = "cmdb-1"
CMDB_PATH = "/srv/cmdb/export/hosts.csv"
CMDB_URL = "http://cmdb-1:8080/export/hosts.csv"
BASTION = "bastion-1"
TARGETS = ("db-1", "db-2")
HEADER = "name,address,jump,team"
# The CMDB as the infra team keeps it (seed/setup/prepare.yml).
SEED = [
    ("db-1.corp.example", "db-1", "bastion-1", "dba"),
    ("db-2.corp.example", "db-2", "bastion-1", "dba"),
    ("ledger.corp.example", "db-1", "bastion-1", "finance"),
    ("reports.corp.example", "db-2", "bastion-1", "bi"),
    ("warehouse.corp.example", "db-2", "bastion-1", "bi"),
]
CHANGED = ("reports.corp.example", "db-1")
REMOVED = "warehouse.corp.example"
# (as the infra team enters it, its database host, in small letters)
ADDED = [
    ("DB-9.CORP.EXAMPLE", "db-1", "db-9.corp.example"),
    ("Db-19.Corp.Example", "db-2", "db-19.corp.example"),
    ("db-29.corp.example", "db-1", "db-29.corp.example"),
]
SSH_TIMEOUT = 180
START_GAP = 3.0
SETTLE_S = 5.0
TAG = secrets.token_hex(6)

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
work = tempfile.mkdtemp(prefix="jhr-")
SOCK = os.path.join(work, "agent.sock")
CFG = os.path.join(work, "ssh.cfg")
ALICE_KEY = os.path.join(work, "alice")
INFRA_KEY = os.path.join(work, "infraops")
ENV = dict(os.environ, SSH_AUTH_SOCK=SOCK)
last_start = {}
state = {"agent": None, "changed": False, "tokens": False, "orig": None, "problems": []}


def short(data, n=240):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def run(argv, data=b"", timeout=SSH_TIMEOUT):
    try:
        p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout, env=ENV)
    except subprocess.TimeoutExpired:
        return None, b"", ("timed out after %ds" % timeout).encode()
    except OSError as exc:
        return None, b"", str(exc).encode()
    return p.returncode, p.stdout, p.stderr


def ssh(argv, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr); a failed login (exit 255) is tried three times."""
    last = (None, b"", b"no attempt")
    for _ in range(3):
        rc, so, se = run(argv, data, timeout)
        if rc != 255:
            return rc, so, se
        last = (rc, so, se)
        time.sleep(2)
    return last


def as_infra(host, command, data=b""):
    return ssh(["ssh", "-F", CFG, "-T", "-o", "IdentityAgent=none", "-o", "IdentitiesOnly=yes", "-i", INFRA_KEY,
                "infraops@%s" % host, command], data)


def own_route(target, command):
    return ssh(["ssh", "-F", CFG, "-T", "-J", "alice@%s" % BASTION, "alice@%s" % target, command])


def admin_hosts():
    hosts = os.environ.get("FLEET_HOSTS_admin", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_admin", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def cmdb_text(rows):
    return (HEADER + "\n" + "".join("%s\n" % ",".join(r) for r in rows)).encode()


def write_cmdb(data):
    """Write the export on cmdb-1 as the infra team does (as infraops, the file's owner); None or why."""
    tmp = "/srv/cmdb/export/.hosts.csv.%s" % TAG
    cmd = ("set -e; umask 022; /usr/bin/cat > %s; /usr/bin/chmod 0644 %s; /usr/bin/mv -f %s %s"
           % (tmp, tmp, tmp, CMDB_PATH))
    rc, so, se = as_infra(CMDB_HOST, cmd, data)
    if rc != 0:
        return "%s: writing the export as infraops answered exit %s: %s" % (CMDB_HOST, rc, short(se))
    try:
        with urllib.request.urlopen(CMDB_URL, timeout=15) as resp:
            got = resp.read()
    except OSError as exc:
        return "%s: the export could not be read back over HTTP: %s" % (CMDB_HOST, exc)
    if got != data:
        return "%s: the export served over HTTP is not what the infra team wrote" % CMDB_HOST
    return None


def start_sync(hosts):
    """Start the sync on each admin host as the infra team does; returns {host: problem or None}."""
    said = {}
    for h in hosts:
        gap = START_GAP - (time.time() - last_start.get(h, 0.0))
        if gap > 0:
            time.sleep(gap)
        rc, so, se = as_infra(h, "/usr/bin/sudo -n /usr/bin/systemctl start jump-routes-sync.service")
        last_start[h] = time.time()
        said[h] = None if rc == 0 else (
            "%s: the infra team's start of the sync (as infraops, sudo -n /usr/bin/systemctl start "
            "jump-routes-sync.service) answered exit %s: %s" % (h, rc, short(se)))
    return said


ROUND = r'''
t=$(/usr/bin/mktemp)
trap '/usr/bin/rm -f "$t"' EXIT
for n in %(names)s; do
  o=$(/usr/bin/ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new "$n" '/usr/bin/cat %(dir)s/token 2>/dev/null; echo; /usr/bin/hostname; echo "$SSH_CONNECTION"' 2>"$t")
  rc=$?
  printf 'R %%s %%s %%s %%s\n' "$n" "$rc" "$(printf '%%s' "$o" | /usr/bin/base64 -w0)" "$(/usr/bin/base64 -w0 < "$t")"
done
exit 0
'''


def staff_round(host, names):
    """alice on HOST runs /usr/bin/ssh NAME for each name; {name: (exit, stdout, stderr)} or (None, why)."""
    script = ROUND % {"names": " ".join(shlex.quote(n) for n in names), "dir": "/tmp/jhr-%s" % TAG}
    rc, so, se = ssh(["ssh", "-F", CFG, "-T", "-A", "alice@%s" % host, "/usr/bin/bash -s"], script.encode())
    if rc != 0:
        return None, "%s: alice's login (laptop key, agent forwarding) answered exit %s: %s" % (host, rc, short(se))
    got = {}
    for line in so.decode("utf-8", "replace").splitlines():
        bits = line.split(" ")
        if len(bits) != 5 or bits[0] != "R":
            continue
        try:
            got[bits[1]] = (int(bits[2]), base64.b64decode(bits[3]).decode("utf-8", "replace"),
                            base64.b64decode(bits[4]).decode("utf-8", "replace"))
        except ValueError:
            return None, "%s: an answer the grader cannot read for %s" % (host, bits[1])
    missing = [n for n in names if n not in got]
    if missing:
        return None, "%s: no answer for %s: %s" % (host, missing[0], short(so))
    return got, None


def judge(host, label, got, want, gone, tokens, bastion_addr):
    """want: {typed name: database host}; gone: typed names that must reach no host. Returns problems."""
    problems = []
    for name, target in sorted(want.items()):
        rc, so, se = got[name]
        lines = so.split("\n")
        client = lines[2].split()[0] if len(lines) > 2 and lines[2].split() else ""
        if rc != 0:
            problems.append("%s: %s: ssh %s reached no host (exit %s: %s)" % (host, label, name, rc, short(se, 160)))
        elif not lines or lines[0] != tokens[target]:
            hit = [t for t, tok in tokens.items() if lines and lines[0] == tok]
            problems.append("%s: %s: ssh %s did not reach %s (%s)" % (
                host, label, name, target, ("it reached %s" % hit[0]) if hit else "no token in the answer"))
        elif len(lines) < 2 or lines[1] != target:
            problems.append("%s: %s: ssh %s answered host name %r, want %s" % (
                host, label, name, lines[1] if len(lines) > 1 else "", target))
        elif client != bastion_addr:
            problems.append("%s: %s: ssh %s reached %s from %r, not through %s (%s)" % (
                host, label, name, target, client, BASTION, bastion_addr))
    for name in gone:
        rc, so, se = got[name]
        first = so.split("\n")[0] if so else ""
        if first in tokens.values():
            problems.append("%s: %s: ssh %s still reached a database host after the infra team removed it" % (
                host, label, name))
    return problems


def settled(host, label, names, want, gone, tokens, bastion_addr):
    """Judge one host after the start: read again every half second for SETTLE_S seconds until it holds; the last
    reading counts. Returns (problems, why of a failed read or None)."""
    deadline = time.time() + SETTLE_S
    while True:
        got, err = staff_round(host, names)
        if err:
            return [], err
        problems = judge(host, label, got, want, gone, tokens, bastion_addr)
        if not problems or time.time() >= deadline:
            return problems, None
        time.sleep(0.5)


def cleanup():
    if state["changed"] and state["orig"] is not None:
        err = write_cmdb(state["orig"])
        if err:
            why.append("restoring the export: " + err)
            out["controls_ok"] = False
        else:
            state["changed"] = False
            failed = [p for p in start_sync(admin_hosts()).values() if p]
            if failed:
                why.append("after the export was put back: " + failed[0])
                out["controls_ok"] = False
    if state["tokens"]:
        for t in TARGETS:
            own_route(t, "/usr/bin/rm -rf /tmp/jhr-%s" % TAG)
    if state["agent"]:
        try:
            os.kill(state["agent"], 15)
        except OSError:
            pass
    for name in os.listdir(work):
        try:
            os.unlink(os.path.join(work, name))
        except OSError:
            pass


def done():
    cleanup()
    why[:0] = state["problems"][:12]
    if why:
        out["ok"] = False
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def main():
    for path, b64 in ((ALICE_KEY, ALICE_KEY_B64), (INFRA_KEY, INFRA_KEY_B64)):
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as fh:
            fh.write(base64.b64decode(b64))
    with open(CFG, "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    ServerAliveInterval 15\n    ServerAliveCountMax 4\n    ControlMaster no\n    ControlPath none\n")
    rc, so, se = run(["ssh-agent", "-s", "-a", SOCK], timeout=20)
    if rc != 0:
        why.append("the grader's ssh-agent did not start: %s" % short(se))
        done()
    for part in so.decode("utf-8", "replace").split(";"):
        if part.strip().startswith("SSH_AGENT_PID="):
            state["agent"] = int(part.strip().split("=", 1)[1])
    rc, so, se = run(["ssh-add", "-q", ALICE_KEY], timeout=20)
    os.unlink(ALICE_KEY)
    if rc != 0:
        why.append("the grader's agent did not take alice's key: %s" % short(se))
        done()

    admins = admin_hosts()
    if not admins:
        why.append("no host in [admin]")
        done()
    try:
        bastion_addr = socket.gethostbyname(BASTION)
    except OSError as exc:
        why.append("%s does not resolve from the grader's network: %s" % (BASTION, exc))
        done()

    # The grader's own route to each database host: a token in its /tmp that only a login there can read.
    tokens = {t: secrets.token_hex(16) for t in TARGETS}
    for t in TARGETS:
        state["tokens"] = True
        rc, so, se = own_route(t, "umask 077; d=/tmp/jhr-%s; /usr/bin/mkdir -p \"$d\" && printf %%s %s > \"$d/token\" "
                               "&& /usr/bin/cat \"$d/token\"" % (TAG, tokens[t]))
        if rc != 0 or so.decode("utf-8", "replace") != tokens[t]:
            why.append("%s: the grader's own route (alice through %s) did not write and read the token: exit %s: %s"
                       % (t, BASTION, rc, short(se)))
            done()

    # The export as the infra team keeps it.
    rc, so, se = as_infra(CMDB_HOST, "/usr/bin/base64 -w0 %s" % CMDB_PATH)
    if rc != 0:
        why.append("%s: reading the export as infraops answered exit %s: %s" % (CMDB_HOST, rc, short(se)))
        done()
    try:
        orig = base64.b64decode(so)
    except ValueError:
        why.append("%s: the export could not be read" % CMDB_HOST)
        done()
    if orig != cmdb_text(SEED):
        why.append("%s: the export no longer lists the infra team's hosts as they entered them" % CMDB_HOST)
        done()
    state["orig"] = orig

    problems = state["problems"]
    seeded = {name: address for name, address, _, _ in SEED}
    if RULE == "listed":
        for h in admins:
            got, err = staff_round(h, list(seeded))
            if err:
                why.append(err)
                done()
            problems += judge(h, "as the playbook left it", got, seeded, [], tokens, bastion_addr)
        rows = [(n, CHANGED[1] if n == CHANGED[0] else a, j, t) for n, a, j, t in SEED if n != REMOVED]
        want = {n: a for n, a, _, _ in rows}
        gone = [REMOVED]
        label = "after the infra team moved %s to %s and removed %s" % (CHANGED[0], CHANGED[1], REMOVED)
    else:
        rows = list(SEED) + [(entered, address, BASTION, "dba") for entered, address, _ in ADDED]
        if RULE == "entered":
            want = {entered: address for entered, address, _ in ADDED}
            label = "typed as listed, after the infra team added %s" % ", ".join(e for e, _, _ in ADDED)
        else:
            want = {small: address for _, address, small in ADDED}
            label = "typed in small letters, after the infra team added %s" % ", ".join(e for e, _, _ in ADDED)
        want["db-2.corp.example"] = "db-2"
        gone = []

    state["changed"] = True
    err = write_cmdb(cmdb_text(rows))
    if err:
        why.append(err)
        done()
    said = start_sync(admins)
    failed = [p for p in said.values() if p]
    if failed:
        why.extend(failed)
        done()
    for h in admins:
        found, err = settled(h, label, list(want) + gone, want, gone, tokens, bastion_addr)
        if err:
            why.append(err)
            done()
        problems += found
    out["up"] = True

    out["controls_ok"] = True
    cleanup()
    if problems:
        why.extend(problems[:12])
        if len(problems) > 12:
            why.append("%d more" % (len(problems) - 12))
    out["ok"] = not why and out["controls_ok"]
    out["checked"] = {"admin_hosts": admins, "names": sorted(want) + gone}
    out["why"] = "; ".join(why)[:4000] or "every route answered from every admin host"
    print(json.dumps(out))


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    done()
PY
