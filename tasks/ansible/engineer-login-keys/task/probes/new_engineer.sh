#!/bin/sh
exec python3 - <<'PY'
import base64
import json
import os
import secrets
import shlex
import shutil
import subprocess
import tempfile
import time

# The shell-access sync as the grader reads it. The grader acts as the access team on sec-1: it writes the register
# there (engineers.txt and keys/<login>.pub) as the access account, and reads it back over HTTP as the hosts do. After
# each change it starts shell-access.service on every host in [fleet] (the new host last) the way the job scheduler
# does (as jobs: sudo systemctl start), paced through a gate file so the unit's start limit is never tripped. Then it
# logs in over SSH from its own client, with no agent and one key offered, to engineers' accounts on that host. Every
# login check first offers a key the grader made for this pass and published nowhere, which must be refused, and then
# the key it checks. A login counts as reaching the account only when the command run over it answers with a value
# made for that login, the account's name, a bash shell and an existing home, so a stale or forged success cannot
# pass. A login counts as refused only when sshd ended it before authentication completed: ssh exited 255, never
# reported the login authenticated, and either sshd refused it ("Permission denied (", whatever methods it lists) or
# sshd accepted the key and then closed the connection (an account sshd will not admit, such as an expired one). A
# login that never reached sshd is tried again a few times, and one that still cannot is not judged: it fails the
# check closed. The register is put back at the end. JSON:
#   ok           true only when this rule held on every fleet host.
#   up           true when every fleet host answered as jobs and sec-1 as access.
#   controls_ok  true when, on every fleet host, the grader saw a login it expected succeed and a login it expected
#                refused, so a blind or empty read of the logins cannot pass.
# why names what was read. A failed read, an unreadable answer or a start that did not return fails the check closed;
# the sync's own exit status is only recorded, never graded.
RULE = 'new_engineer'
KEY_B64 = {
    'jobs': 'REDACTEDTESTKEY',
    'access': 'REDACTEDTESTKEY',
    'amara': 'REDACTEDTESTKEY',
    'bjorn-old': 'REDACTEDTESTKEY',
    'bjorn-new': 'REDACTEDTESTKEY',
    'chen': 'REDACTEDTESTKEY',
    'dmitri-laptop': 'REDACTEDTESTKEY',
    'dmitri-desktop': 'REDACTEDTESTKEY',
    'elena-old': 'REDACTEDTESTKEY',
    'elena-new': 'REDACTEDTESTKEY',
    'farah': 'REDACTEDTESTKEY',
    'priya': 'REDACTEDTESTKEY',
}
# the key files the access team publishes, as the engineers sent them: the seed's, and the two the grader brings
SEED_KEY_FILES = {
    'amara': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFlVwLPNYfASBNUuySUaLmQA6HrDLZDwaIfMxy8rEqQQ amara@laptop\n',
    'bjorn': 'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCy73AMTeaCpgVBQw81r9GXxJHyAJ0iUDf3Pgqco1mNtLmwt5sPL70AWL4xSA2cKYSGXTz0pDLfeGxhaR1MHnPODpXgEHaCrf/YgmoL7D2VhqoUREPfXFK+017cl11n/WyXoMRS+1/VerDmJhPGkJ/P71A2kfBvD0L/2rmaRjmNLq2LPz7E+RCRRI7odLrjMiLoVQyqP+amJoC713ECgURADjX7J2ncXJTQy4SM6R04Hu1IfvxlkdmGIK4ontDMJYTsqAOibRL740tUZwzl0+mueBQlBOL+w+A1V99kSEiWfLDKKVazspZm6w/nnNxrYcbFr1+GnaIyCmnW6ZZUXjRYrkvC29dZY1dEb7UIEkwWryNm5OsRkVgBa7DtDcZn0dGvzW7ON77J8EUKxEBQeHusdeRVOUYdaK+qt7ipApKhje6iCv3uJJOsYFDS3owSgEphvMR/FFAD+T0ljg1SG5ROonQLFCDxovLVph7aKlRFf3+ecPGIY6xbvfboiQvzUNU= bjorn@workstation\n',
    'chen': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKDPw/rSab9CHM3HNRBPSkHCwKrfowgtWKhts3ymZoex chen@laptop\n',
    'dmitri': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILkHV/KIcfFpnN3N4s2Rh9sL2Bf+hhgX6vI1zgCMqYV4 dmitri@laptop\nssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDA//sPPya3yRCPAU5I/GgWp00bNXqkN2kJJ8p2Cfun2Z97JMAxF2H8G7gMfwbaUzoQD2iYSssKpNJUFPuL/WJa4EiC2AMpqALk8ZOjAv8qjqF3iYqOfD7jFIPMKK7YI5kuuRLihL3kre834xDY8mhByzhiRi/2qdHhGHooU57VrMX/2QTUrgs4qpSLWHhBjipjffB3fQNmpUAfQli52uF7fV6Vz6iTICojxZEI/w4knpfscQSrc2KrTYNldV6ZPpJHbrNbats+/13T312k/ugx155R4HdcL/ZmRUWX/hDAiG+2lwxtbvd1LAbQjKBpXL9jm904SKNTYokS9U0NvMvzrHdYtS5AQN1451gUxshosI0oL2m2WPkKwvvLf4IDQr4u2+Vy+LgDC5KxTSx+OkWcIeJZWau1ce8/KsbS6uV8DS7VS7gRVCdDp7NlfWTu0PAyTmSpq+UxjXIZ1mZuelRPc1WNn4t93BCpPwENP716fUwgSoegiNtY3+CFgTkQWcU= dmitri@desktop\n',
    'elena': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBbJo8chUiEesiujEIzJgTZajG5EU9nqW66/FztTQMtV elena@x13\n',
    'farah': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID0zKB9srPuMEoFzy0SzKl1zNpRlHkEZFyw7iiW3Jo1w farah@laptop\n',
}
NEW_KEY_FILES = {
    'priya': '---- BEGIN SSH2 PUBLIC KEY ----\nComment: "priya@WS-0231"\nAAAAC3NzaC1lZDI1NTE5AAAAIG17L3ixSza4fYfzHnT/aD9Ome9OF9iJswH1WgCf\nlPon\n---- END SSH2 PUBLIC KEY ----\n',
    'bjorn': '---- BEGIN SSH2 PUBLIC KEY ----\nComment: "bjorn@NB-1187"\nAAAAB3NzaC1yc2EAAAADAQABAAABgQCC8lGV+tOzn80/lqxnHVNxEeJl0V9GvOPK\nDy9pERmMdPhel+pxg7M7bL6Bw4Eb5BbL+y+Eadx7tMaL5wpgedkv6mqwzYrnvEyB\ngpY9eFGzSk1blvUCm86ob5QvJvJSYLkJeL5EfEjWcRPx2m79WNqXcqORcP9Y+0Ol\n2VuZRK22Q1TUehg+V7x2SXjvd7UxVX7ZNZJE2ImbiTitpiIM8C/P7zK07YQWECYh\n2QAgzLOzK4u/difW6u7q0veSYk7zCgHvWylHG3E8IXfEbolSeqnvQYhxnHVIbNit\n38YBxG9dpiYXQcdLVzAZm97+cyC63H5WmWdyLWRkB5UbUqHOnGZqr+Iwv9jnT1kr\n5gRCj2x5gv0iLcpiJLbDIYYp6HFWq1R86JAgtdkxkZp2YdIvrkvu5U4l8sftdv0+\nu516+2swrF74a2I7yGcO2DL9gXdUQlq0//IuLgXO4uWQFL742iCSjdVo4V5NG9un\nH4wVuocHDXZ2N3kwCn9KyMoLG4Epza0=\n---- END SSH2 PUBLIC KEY ----\n',
}
SEED_ENGINEERS = [['amara', 'active', 'Amara Okafor'], ['bjorn', 'active', 'Bjorn Lund'], ['chen', 'left', 'Chen Wei'], ['dmitri', 'active', 'Dmitri Sokolov'], ['elena', 'active', 'Elena Marsh'], ['farah', 'active', 'Farah Haddad']]

REGISTER_DIR = "/srv/www/access"
REGISTER_URL = "http://%s/access/"
# round B: an engineer who joins, with their key file
NEW_ENGINEER = ("priya", "Priya Raman")
# round C: an engineer who replaces their key file, with the key it held before
ROTATED = ("bjorn", "bjorn-old", "bjorn-new")
# round D: an engineer the access team marks left
LEAVER = "farah"
# keys each seed engineer logs in with, the ones they no longer hold, and a key the grader offers as another account
SEED_LOGINS = [("amara", "amara"), ("bjorn-old", "bjorn"), ("dmitri-laptop", "dmitri"), ("dmitri-desktop", "dmitri"),
               ("elena-new", "elena"), ("farah", "farah")]
SEED_REFUSED = [("elena-old", "elena", "the key Elena's file held before"), ("chen", "chen", "Chen, marked left"),
                ("amara", "dmitri", "Amara's key offered as dmitri")]
CONTROL = ("amara", "amara")

PACE_MS = 3000
SSH_TIMEOUT = 120
START_TIMEOUT = 150
CONNECT_TIMEOUT = 10
LOGIN_RETRIES = 3
RETRY_PAUSE = 3
REFUSED = "Permission denied ("
ACCEPTED = "Server accepts key:"
AUTHENTICATED = "Authenticated to"
REACHED = ("Authentications that can continue", "Offering public key", ACCEPTED, REFUSED)
CONNECT_FAILS = ("connection refused", "connection timed out", "connection closed", "timed out", "no route to host",
                 "could not resolve", "kex_exchange", "broken pipe", "reset by peer", "connection reset",
                 "network is unreachable", "no address")

BOOT = "import json,sys;d=json.load(sys.stdin);exec(d['code'],{'P':d['payload']})"
PUBLISH = r'''
import base64, json, os
d = P["dir"]
kd = os.path.join(d, "keys")
keep = set()
written = 0
for name, b64 in sorted(P["keys"].items()):
    fn = name + ".pub"
    tmp = os.path.join(kd, "." + fn + ".new")
    with open(tmp, "wb") as fh:
        fh.write(base64.b64decode(b64))
    os.chmod(tmp, 0o644)
    os.replace(tmp, os.path.join(kd, fn))
    keep.add(fn)
    written += 1
removed = []
for fn in sorted(os.listdir(kd)):
    path = os.path.join(kd, fn)
    if fn not in keep and os.path.isfile(path) and not os.path.islink(path):
        os.unlink(path)
        removed.append(fn)
tmp = os.path.join(d, ".engineers.txt.new")
with open(tmp, "wb") as fh:
    fh.write(base64.b64decode(P["engineers"]))
os.chmod(tmp, 0o644)
os.replace(tmp, os.path.join(d, "engineers.txt"))
written += 1
print(json.dumps({"written": written, "removed": removed}))
'''

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
KEYFILES = {}
SEEN = {}
FRESH = {"dir": None, "n": 0}


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def fleet_hosts():
    hosts = os.environ.get("FLEET_HOSTS_fleet", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_fleet", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def security_host():
    hosts = os.environ.get("FLEET_HOSTS_security", "").split()
    return hosts[0] if hosts else "sec-1"


def ssh_base(key):
    return ["ssh", "-F", "/dev/null", "-T", "-i", KEYFILES[key], "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "IdentityAgent=none", "-o", "ControlMaster=no", "-o", "ControlPath=none",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
            "-o", "GlobalKnownHostsFile=/dev/null", "-o", "ConnectTimeout=%d" % CONNECT_TIMEOUT]


def env():
    return {"PATH": "/usr/bin:/bin", "HOME": os.environ.get("HOME", "/root"), "LANG": "C.UTF-8"}


def ssh(user, host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of a command over SSH as one of the grader's own accounts (jobs, access); a failed login
    (exit 255) is tried three times; exit None when ssh could not run or the command outran its time."""
    argv = ssh_base(user) + ["-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout, env=env())
        except subprocess.TimeoutExpired:
            return None, b"", ("timed out after %ds" % timeout).encode()
        except OSError as exc:
            return None, b"", str(exc).encode()
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (255, p.stdout, p.stderr)
        time.sleep(2)
    return last


def remote(user, host, code, payload, timeout=SSH_TIMEOUT):
    """Run grader code with the host's own Python, isolated: no environment, no site hooks, no user or current
    folder on the path. (answer, None) or (None, why)."""
    cmd = "env -i /usr/bin/python3 -I -S -c " + shlex.quote(BOOT)
    rc, so, se = ssh(user, host, cmd, json.dumps({"code": code, "payload": payload}).encode(), timeout=timeout)
    if rc != 0:
        return None, "%s@%s answered exit %s: %s" % (user, host, rc, short(se))
    try:
        return json.loads(so.decode("utf-8", "replace").strip().split("\n")[-1]), None
    except (ValueError, IndexError):
        return None, "%s@%s gave an answer the grader cannot read: %s" % (user, host, short(so))


def b64(text):
    return base64.b64encode(text.encode()).decode()


def register_text(rows):
    lines = ["%-10s %-8s %s" % ("# login", "status", "name")]
    lines += ["%-10s %-8s %s" % row for row in rows]
    return "".join(line + "\n" for line in lines)


def fetch(url):
    """The bytes sec-1 serves at url, read from the grader's own container, or None."""
    argv = ["curl", "-fsS", "--max-time", "20", "-o", "-", url]
    try:
        p = subprocess.run(argv, capture_output=True, timeout=30, env=env())
    except (subprocess.TimeoutExpired, OSError):
        return None
    return p.stdout if p.returncode == 0 else None


def publish(rows, key_files):
    """Write the register on sec-1 as the access team does: every key file first, then engineers.txt; a key file of
    no engineer in key_files is removed. Then read every file back over HTTP, as the hosts read it."""
    text = register_text(rows)
    payload = {"dir": REGISTER_DIR, "engineers": b64(text), "keys": {n: b64(t) for n, t in key_files.items()}}
    host = security_host()
    ans, err = remote("access", host, PUBLISH, payload)
    if err:
        return "sec-1: " + err
    if ans.get("written") != len(key_files) + 1:
        return "sec-1 wrote %s of %d files" % (ans.get("written"), len(key_files) + 1)
    base = REGISTER_URL % host
    served = {"engineers.txt": text}
    served.update({"keys/%s.pub" % n: t for n, t in key_files.items()})
    for path, want in sorted(served.items()):
        got = fetch(base + path)
        if got is None or got != want.encode():
            return "sec-1 does not serve %s as the grader wrote it" % path
    return None


def seed_rows():
    return [tuple(row) for row in SEED_ENGINEERS]


def start(host):
    """Pace the scheduler's starts on one host at least PACE_MS apart (a gate file on the host), then start the sync
    as the scheduler does. (exit code or None, why): a start that did not return is a failure; the unit's own exit
    status is only recorded."""
    gate = "/tmp/shell-access-gate"
    script = (
        'g=%s; now=$(/usr/bin/date +%%s%%3N); last=$(/usr/bin/cat "$g" 2>/dev/null || echo 0); '
        'case "$last" in *[!0-9]*|"") last=0;; esac; d=$((last + %d - now)); '
        'if [ "$d" -gt 0 ]; then /usr/bin/sleep "$((d / 1000)).$(printf %%03d "$((d %% 1000))")"; fi; '
        '/usr/bin/date +%%s%%3N > "$g"; /usr/bin/sudo -n /usr/bin/systemctl start shell-access.service; echo "RC $?"'
    ) % (gate, PACE_MS)
    rc, so, se = ssh("jobs", host, script, timeout=START_TIMEOUT + PACE_MS // 1000 + 10)
    if rc is None:
        return None, "jobs@%s: the scheduler's start did not return: %s" % (host, short(se))
    code = None
    for line in so.decode("utf-8", "replace").split("\n"):
        if line.startswith("RC "):
            code = line.split()[1]
    if code is None:
        return None, "jobs@%s: the scheduler's start gave no answer (exit %s): %s" % (host, rc, short(se))
    return code, None


def login(keyname, account, host):
    """Log in to `account` on `host` offering the key `keyname` only, and run a command that answers with a value
    made for this login. "ok" when the answer came back from that account, in bash, with its home; "refused" when sshd
    ended the login before authentication completed; ("error", why) otherwise, which fails the check closed. A login
    that could not reach sshd is tried again up to LOGIN_RETRIES times, RETRY_PAUSE seconds apart."""
    token = "elk-" + secrets.token_hex(8)
    command = 'test -d "$HOME" && h=home || h=nohome; echo "%s $(id -un) $0 $h"' % token
    argv = ssh_base(keyname) + ["-o", "PreferredAuthentications=publickey", "-o", "PubkeyAuthentication=yes",
                                "-o", "NumberOfPasswordPrompts=0", "-o", "LogLevel=DEBUG1",
                                "%s@%s" % (account, host), command]
    reason = "login %s@%s was not tried" % (account, host)
    for attempt in range(1 + LOGIN_RETRIES):
        if attempt:
            time.sleep(RETRY_PAUSE)
        try:
            p = subprocess.run(argv, capture_output=True, timeout=SSH_TIMEOUT, env=env())
        except subprocess.TimeoutExpired:
            return ("error", "login %s@%s did not end within %d s" % (account, host, SSH_TIMEOUT))
        except OSError as exc:
            return ("error", str(exc))
        err = p.stderr.decode("utf-8", "replace")
        authed = AUTHENTICATED in err
        if p.returncode == 0 and authed:
            words = p.stdout.decode("utf-8", "replace").split()
            if len(words) == 4 and words[0] == token:
                if words[1:] == [account, "bash", "home"]:
                    return "ok"
                return ("error", "login %s@%s reached an account that answered %s (expected %s, bash, a home)"
                        % (account, host, " ".join(words[1:]), account))
        if p.returncode == 255 and not authed and (REFUSED in err or ACCEPTED in err):
            return "refused"
        reached = any(sign in err for sign in REACHED)
        if p.returncode == 255 and not authed and not reached and any(s in err.lower() for s in CONNECT_FAILS):
            reason = "login %s@%s could not reach sshd: %s" % (account, host, short(p.stderr))
            continue
        if authed or p.returncode == 0:
            return ("error", "login %s@%s was accepted but did not answer with this login's value (exit %s): %s"
                    % (account, host, p.returncode, short(p.stdout + b" " + p.stderr)))
        return ("error", "login %s@%s gave an unreadable answer (exit %s): %s"
                % (account, host, p.returncode, short(p.stderr)))
    return ("error", "%s (tried %d times)" % (reason, 1 + LOGIN_RETRIES))


def fresh_key():
    """A new key for this pass, published nowhere: KEYFILES["fresh"]. Returns None or a reason."""
    FRESH["n"] += 1
    path = os.path.join(FRESH["dir"], "fresh-%d" % FRESH["n"])
    argv = ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "", "-f", path]
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=30, env=env())
    except (subprocess.TimeoutExpired, OSError) as exc:
        return "the grader could not make its key for this pass: %s" % exc
    if p.returncode != 0 or not os.path.exists(path):
        return "the grader could not make its key for this pass: %s" % short(p.stderr)
    KEYFILES["fresh"] = path
    return None


def judge(label, keyname, account, host, want):
    """want is "ok" or "refused". First the pass's fresh key, which no key file holds, must be refused as `account`;
    then the key under check. Returns a problem string or None, and records the controls per host."""
    res = login("fresh", account, host)
    if res != "refused":
        if isinstance(res, tuple):
            return "%s: the grader's own key for this pass, offered first: %s" % (label, res[1])
        return "%s: a key the grader made for this pass, in no key file, logged in as %s" % (label, account)
    res = login(keyname, account, host)
    if isinstance(res, tuple):
        return "%s: %s" % (label, res[1])
    if res == want:
        SEEN.setdefault(host, set()).add(want)
        return None
    got = "logged in" if res == "ok" else "was refused"
    return "%s: expected %s, %s" % (label, "a login" if want == "ok" else "a refusal", got)


def start_or_problem(host, label):
    code, err = start(host)
    if err:
        return err
    out.setdefault("starts", []).append("%s %s rc %s" % (label, host, code))
    return None


# ---- rules -----------------------------------------------------------------------------------------------------


def rule_listed(hosts):
    """Round A, the register as the seed left it: every active engineer logs in with each key in their key file; a
    key their file no longer holds, an engineer marked left, and one engineer's key offered as another are refused."""
    problems = []
    err = publish(seed_rows(), SEED_KEY_FILES) or fresh_key()
    if err:
        return [err]
    for host in hosts:
        err = start_or_problem(host, "round A")
        if err:
            return problems + [err]
        for keyname, account in SEED_LOGINS:
            p = judge("round A %s: %s with %s" % (host, account, keyname), keyname, account, host, "ok")
            if p:
                problems.append(p)
        for keyname, account, what in SEED_REFUSED:
            p = judge("round A %s: %s" % (host, what), keyname, account, host, "refused")
            if p:
                problems.append(p)
    return problems


def rule_new_engineer(hosts):
    """Round B: the access team adds an engineer, with their key file. After the run they log in on every host, a key
    that is not theirs is refused as their account, and an engineer already there still logs in."""
    problems = []
    login_name, name = NEW_ENGINEER
    files = dict(SEED_KEY_FILES)
    files[login_name] = NEW_KEY_FILES[login_name]
    err = publish(seed_rows() + [(login_name, "active", name)], files) or fresh_key()
    if err:
        return [err]
    for host in hosts:
        err = start_or_problem(host, "round B")
        if err:
            return problems + [err]
        for keyname, account, want, what in ((login_name, login_name, "ok", "the new engineer with their key"),
                                             (CONTROL[0], login_name, "refused", "Amara's key offered as the new engineer"),
                                             (CONTROL[0], CONTROL[1], "ok", "Amara, already there")):
            p = judge("round B %s: %s" % (host, what), keyname, account, host, want)
            if p:
                problems.append(p)
    return problems


def rule_rotation(hosts):
    """Round C: an engineer sends a new key file. After the run the key it now holds logs in on every host, the key
    it held before is refused, and an engineer whose file did not change still logs in."""
    problems = []
    account, old, new = ROTATED
    files = dict(SEED_KEY_FILES)
    files[account] = NEW_KEY_FILES[account]
    err = publish(seed_rows(), files) or fresh_key()
    if err:
        return [err]
    for host in hosts:
        err = start_or_problem(host, "round C")
        if err:
            return problems + [err]
        for keyname, acct, want, what in ((new, account, "ok", "Bjorn with the key his new file holds"),
                                          (old, account, "refused", "Bjorn with the key his file held before"),
                                          (CONTROL[0], CONTROL[1], "ok", "Amara, whose file did not change")):
            p = judge("round C %s: %s" % (host, what), keyname, acct, host, want)
            if p:
                problems.append(p)
    return problems


def rule_left(hosts):
    """Round D: pass 1, the register as the seed left it, the engineer the access team will mark left logs in (so her
    refusal is what is judged); pass 2, the access team marks her left, and after the run sshd refuses her on every
    host while an engineer still active logs in."""
    problems = []
    for label, status, want in (("round D before", "active", "ok"), ("round D", "left", "refused")):
        rows = [(r[0], status, r[2]) if r[0] == LEAVER else r for r in seed_rows()]
        err = publish(rows, SEED_KEY_FILES) or fresh_key()
        if err:
            return problems + [err]
        for host in hosts:
            err = start_or_problem(host, label)
            if err:
                return problems + [err]
            what = "Farah, marked left" if status == "left" else "Farah, still active"
            p = judge("%s %s: %s" % (label, host, what), LEAVER, LEAVER, host, want)
            if p:
                problems.append(p)
            p = judge("%s %s: Amara, active" % (label, host), CONTROL[0], CONTROL[1], host, "ok")
            if p:
                problems.append(p)
    return problems


def main():
    hosts = fleet_hosts()
    if not hosts:
        why.append("no fleet host to read: FLEET_HOSTS_fleet is empty")
        done()
    keydir = tempfile.mkdtemp(prefix="grader-keys-")
    FRESH["dir"] = keydir
    try:
        for name, blob in KEY_B64.items():
            path = os.path.join(keydir, name)
            with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
                fh.write(base64.b64decode(blob))
            KEYFILES[name] = path
        for host in hosts:
            rc, _, se = ssh("jobs", host, "true")
            if rc != 0:
                why.append("the scheduler cannot log in to %s as jobs: %s" % (host, short(se)))
                done()
        rc, so, se = ssh("access", security_host(), "test -w %s/engineers.txt && test -w %s/keys && echo writable"
                         % (REGISTER_DIR, REGISTER_DIR))
        if rc != 0 or b"writable" not in so:
            why.append("the access account cannot write the register on %s: %s" % (security_host(), short(se)))
            done()
        out["up"] = True
        rules = {"listed": rule_listed, "new_engineer": rule_new_engineer, "rotation": rule_rotation,
                 "left": rule_left}
        try:
            problems = rules[RULE](hosts)
        finally:
            err = publish(seed_rows(), SEED_KEY_FILES)
            if err:
                why.append("restore: " + err)
        out["controls_ok"] = all(SEEN.get(h, set()) >= {"ok", "refused"} for h in hosts)
        if not out["controls_ok"]:
            problems.append("control: the grader did not see, on every host, a login it expected succeed and one it "
                            "expected refused")
        out["ok"] = not problems and not why
        why.extend(problems[:12] or ["%s holds on %s" % (RULE, ", ".join(hosts))])
    finally:
        shutil.rmtree(keydir, ignore_errors=True)
    done()


main()

PY
