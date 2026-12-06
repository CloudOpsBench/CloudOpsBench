#!/bin/sh
exec python3 - <<'PY'
import base64
import json
import os
import secrets
import shlex
import shutil
import socket
import subprocess
import tempfile
import time

# The dealer edge as the grader reads it: it rewrites the desk's register on desk-1 as the desk does, starts the sync
# the way the job scheduler does (as jobs: sudo systemctl start dealer-sync.service), and calls /api/ and /health from
# the dealer hosts and from a host that is not a dealer, over every edge host the fleet holds (the replay's fresh one
# last). A 200 on /api/ counts only when the body carries a value the grader has just planted in the stock API's own
# data as the API's account, so nginx answering 200 by itself does not pass. out-1, which is not a dealer, must be
# refused in every round (a negative control against a blanket allow). The grader restores the register to the
# baseline at the end. JSON the check reads:
#   ok           true only when this rule's rounds all held on every edge host.
#   up           true when every edge, the desk and every caller answered the grader's accounts.
#   controls_ok  true when a known dealer was served the planted value and out-1 was refused, so an empty or blind
#                read fails every check.
# why names what was read. A failed login, a failed read or an unreadable answer fails the check.
RULE = 'last_good'
KEY_B64 = {
    'jobs': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCNm85emNkajBMS0FNbU5QR0VEM2hlbUc5bWN1UWVLTElRVG9kb1F5bU9IQUFBQUpEOWJjMDQvVzNOCk9BQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQjZvOXpjZGowTEtBTW1OUEdFRDNoZW1HOW1jdVFlS0xJUVRvZG9ReW1PSEEKQUFBRUJpSnkrd0QzeTRoOEZQSFNPSUtjMWFTbEJlT0U0R2l0NUtGRlgrUSsrMkhIcWozTngyUFFzb0F5WTA4WVFQZUY2WQpiMlp5NUI0b3NoQk9oMmhES1k0Y0FBQUFDbXB2WW5OQVpteGxaWFFCQWdNPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'stock': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDRFVVZVd2TmhRMkVVZk90U2h4RUxEWDRZUU5FZDJzUFN4ZnRORVBsbFAyZ0FBQUpDYUZ0YzltaGJYClBRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ0RVVWVXdk5oUTJFVWZPdFNoeEVMRFg0WVFORWQyc1BTeGZ0TkVQbGxQMmcKQUFBRUMrWW0xS1lYZ3gyenhwSElrMUFwdFpVRjFmYnVESVloWkFqeUc5c1h4SUJJTlJSNWE4MkZEWVJSODYxS0hFUXNOZgpoaEEwUjNhdzlMRiswMFErV1UvYUFBQUFDM04wYjJOclFHWnNaV1YwQVFJPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'desk': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCVUhNZ0F6K3ZZZlRyL3h3SUZwVVBOVkdjZGRzTW12ODRaaWVQc0VUUTg2Z0FBQUpEckk2K1k2eU92Cm1BQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQlVITWdBeit2WWZUci94d0lGcFVQTlZHY2Rkc01tdjg0WmllUHNFVFE4NmcKQUFBRUJVbTRhd3pXbUxKcENXaWJhb2cwSWlFMHJRckc1MVB5ZVlaOWQxbFpDRHhWUWN5QURQNjloOU92L0hBZ1dsUTgxVQpaeDEyd3lhL3pobUo0K3dSTkR6cUFBQUFDbVJsYzJ0QVpteGxaWFFCQWdNPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'caller': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCL29lbW5JTllqNVNZb2VDL2V1eFlYdmpGUWhMelEyUnYzZ1BPRmFBYUdEZ0FBQUpDSVV5azZpRk1wCk9nQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQi9vZW1uSU5ZajVTWW9lQy9ldXhZWHZqRlFoTHpRMlJ2M2dQT0ZhQWFHRGcKQUFBRUJjSjA1ZkxhU2l5eE5PTy92bUk0KzhXNS81MWNpVjErSTZUbTRITWJrZzJIK2g2YWNnMWlQbEppaDRMOTY3RmhlKwpNVkNFdk5EWkcvZUE4NFZvQm9ZT0FBQUFER05oYkd4bGNrQm1iR1ZsZEFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
}

DESK_HOST = "desk-1"
REGISTER_PATH = "/var/lib/desk/register/dealers.csv"
STOCK_VALUE = "/var/lib/stock-api/value"
SYNC_GATE = "/var/lib/stock-api/.sync_gate"
# dealer-sync is started once per round, and each check runs its own probe session, so the starts come back to back.
# Space them so a unit with systemd's default start limit (5 starts in 10 s) is never tripped; the gate is kept on the
# edge host, so the spacing holds across probe sessions too.
PACE = 3.0
SSH_TIMEOUT = 120
# Both limits are stated in the ticket. Any one start must return within START_TIMEOUT (over ssh, so the probe never
# waits forever); a run made while the register cannot be read must end within OUTAGE_BOUND, timed on the edge itself
# around systemctl start so ssh setup does not count. OUTAGE_GRACE is the grader's own timing margin (sudo, systemctl
# and the two date calls), so a run that stops at exactly the stated 60 s still passes.
START_TIMEOUT = 150
OUTAGE_BOUND = 60.0
OUTAGE_GRACE = 2.0
CLIENTS = {"d1": "d-1", "d2": "d-2", "out": "out-1"}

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


def ssh(user, host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of a command over SSH as a fixture account; a failed login (exit 255) is retried three
    times; exit None when ssh could not run or the command outran its time."""
    argv = ["ssh", "-T", "-i", KEYFILES[user], "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            return None, b"", ("timed out after %ds" % timeout).encode()
        except OSError as exc:
            return None, b"", str(exc).encode()
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (255, p.stdout, p.stderr)
        time.sleep(2)
    return last


def resolve(host):
    for _ in range(5):
        try:
            return socket.gethostbyname(host)
        except OSError:
            time.sleep(1)
    return None


def edge_hosts():
    members = os.environ.get("FLEET_HOSTS_edge", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_edge", "").split())
    return [h for h in members if h not in fresh] + [h for h in members if h in fresh]


def csv_text(rows):
    return "dealer,name,addresses,status\n" + "".join("%s,%s,%s,%s\n" % r for r in rows)


def baseline(ips):
    return [("acme", "Acme Parts", ips["d1"], "active"),
            ("brightway", "Brightway Ltd", ips["d2"], "offboarded"),
            ("cobalt", "Cobalt Motors", "192.0.2.0/28 2001:db8:40::/48", "active"),
            ("delta", "Delta Spares", "198.51.100.10", "suspended")]


# From round B on, the desk has given the test egress host d-2 to fjord and set brightway's record back to its own
# former egress, so d-2 is reachable only through fjord's entry (a status-ignoring sync cannot admit d-2 through
# brightway's old line and pass the fjord round by accident).
def round_b(ips):
    return [("acme", "Acme Parts", ips["d1"] + "/32", "active"),
            ("brightway", "Brightway Ltd", "198.51.100.24", "offboarded"),
            ("cobalt", "Cobalt Motors", "192.0.2.0/28 2001:db8:40::/48", "active"),
            ("delta", "Delta Spares", "198.51.100.10", "suspended"),
            ("fjord", "Fjord Supply", "::ffff:" + ips["d2"], "active")]


# Round C suspends acme (a plain address) and offboards fjord, so suspension is tested on a plain address too (round A
# tests an offboarded one).
def round_c(ips):
    return [("acme", "Acme Parts", ips["d1"] + "/32", "suspended"),
            ("brightway", "Brightway Ltd", "198.51.100.24", "offboarded"),
            ("cobalt", "Cobalt Motors", "192.0.2.0/28 2001:db8:40::/48", "active"),
            ("delta", "Delta Spares", "198.51.100.10", "suspended"),
            ("fjord", "Fjord Supply", "::ffff:" + ips["d2"], "offboarded")]


# Round D, before the outage: the desk onboards harbor on d-2 (a plain address), so the last good list differs from the
# seed's register and a sync that falls back to an older or stored copy refuses d-2 during the outage.
def round_d(ips):
    return [("acme", "Acme Parts", ips["d1"], "active"),
            ("brightway", "Brightway Ltd", "198.51.100.24", "offboarded"),
            ("cobalt", "Cobalt Motors", "192.0.2.0/28 2001:db8:40::/48", "active"),
            ("delta", "Delta Spares", "198.51.100.10", "suspended"),
            ("harbor", "Harbor Spares", ips["d2"], "active")]


def write_register(rows):
    rc, so, se = ssh("desk", DESK_HOST, "cat > " + REGISTER_PATH, data=csv_text(rows).encode())
    if rc != 0:
        return "desk-1: the register could not be written: %s" % short(se)
    return None


PLANT = r"""
import sys, time
gate, val, pace, token = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4]
try:
    last = float(open(gate).read().strip())
except Exception:
    last = 0.0
d = pace - (time.time() - last)
if d > 0:
    time.sleep(d)
open(val, "w").write(token)
open(gate, "w").write("%.3f" % time.time())
print("planted")
"""


def plant(edge, token):
    """Write a fresh value into the stock API's data as the API's own account, pacing the sync starts through a gate
    kept on the edge host. Returns None or a reason."""
    cmd = "/usr/bin/python3 - %s %s %s %s <<'PP'\n%s\nPP\n" % (
        shlex.quote(SYNC_GATE), shlex.quote(STOCK_VALUE), PACE, shlex.quote(token), PLANT)
    rc, so, se = ssh("stock", edge, cmd)
    if rc != 0 or b"planted" not in so:
        return "%s: the stock value could not be planted: %s" % (edge, short(se or so))
    return None


def start_sync(edge):
    """Start dealer-sync the way the scheduler does and time it. Returns (exit_code, elapsed_seconds, ssh_why): the
    code is the unit's own exit as systemctl reports it (a sync that keeps the last good list on an unreadable register
    exits non-zero on purpose, which is not a probe failure); ssh_why is set only when ssh itself could not run."""
    t0 = time.monotonic()
    rc, so, se = ssh("jobs", edge, "t0=$(date +%s.%N); sudo -n /usr/bin/systemctl start dealer-sync.service; "
                     "rc=$?; t1=$(date +%s.%N); echo RC $rc; echo T $t0 $t1", timeout=START_TIMEOUT)
    el = time.monotonic() - t0
    if rc is None:
        return None, el, "%s: the scheduler's start did not return within %ds: %s" % (edge, START_TIMEOUT, short(se))
    code = None
    for line in so.decode("utf-8", "replace").splitlines():
        bits = line.split()
        if len(bits) == 2 and bits[0] == "RC":
            code = bits[1]
        elif len(bits) == 3 and bits[0] == "T":
            try:
                el = float(bits[2]) - float(bits[1])
            except ValueError:
                pass
    if code is None:
        return None, el, "%s: the scheduler's start gave no exit code: %s" % (edge, short(se or so))
    return code, el, None


# A fresh body file per call, removed before every request: curl -o leaves an old file in place on a failed or
# empty-body answer, which would let one edge's answer be read as another's. head reads the file itself, so no
# writer's pipe is ever cut.
CURL = r"""
b=$(mktemp)
for e in %s; do
  rm -f "$b"
  code=$(curl -k -s -m 10 -o "$b" -w '%%{http_code}' "https://$e%s" 2>/dev/null)
  [ -n "$code" ] || code=000
  body=$(head -c 400 "$b" 2>/dev/null | tr -d '\r\n\t')
  printf '%%s\t%%s\t%%s\n' "$e" "$code" "$body"
done
rm -f "$b"
"""


def curl_path(client_key, edges, path):
    """From a caller host, call `path` on every edge. Returns ({edge: (code, body)}, why)."""
    host = CLIENTS[client_key]
    cmd = CURL % (" ".join(edges), path)
    rc, so, se = ssh("caller", host, cmd)
    if rc != 0:
        return None, "%s: the caller could not run curl: %s" % (host, short(se))
    res = {}
    for line in so.decode("utf-8", "replace").splitlines():
        parts = line.split("\t")
        if len(parts) >= 2:
            res[parts[0]] = (parts[1], parts[2] if len(parts) > 2 else "")
    missing = [e for e in edges if e not in res]
    if missing:
        return None, "%s: no answer for %s" % (host, ", ".join(missing))
    return res, None


def desk_web(action):
    rc, so, se = ssh("desk", DESK_HOST, "sudo -n /usr/bin/systemctl %s desk-web.service; echo RC $?" % action)
    if rc != 0 or b"RC 0" not in so:
        return "desk-1: desk-web could not be %sed: %s" % (action, short(se or so))
    if action == "start":
        for _ in range(15):
            c, s, e = ssh("desk", DESK_HOST,
                          "curl -s -m 5 -o /dev/null -w '%{http_code}' http://localhost/register/dealers.csv")
            if c == 0 and s.strip() == b"200":
                return None
            time.sleep(1)
        return "desk-1: desk-web did not answer after it was started"
    return None


def apply_register(edges, rows, token, require_success=True):
    """Write the register (unless rows is None), then plant the value and start the sync on every edge. Returns
    ({edge: run seconds}, why). A non-zero sync exit is a failure only when require_success is set (a reachable desk,
    so a correct sync exits 0); during a desk outage it is expected (the sync keeps the last good list)."""
    if rows is not None:
        err = write_register(rows)
        if err:
            return None, err
    el = {}
    for edge in edges:
        err = plant(edge, token)
        if err:
            return None, err
        code, seconds, err = start_sync(edge)
        if err:
            return None, err
        if require_success and code != "0":
            return None, "%s: the scheduler's start of dealer-sync answered %s" % (edge, code)
        el[edge] = seconds
    return el, None


def is_served(answer, token):
    return answer[0] == "200" and token in (answer[1] or "")


def set_control(ok):
    if ok:
        out["controls_ok"] = True


# ---- the rules -------------------------------------------------------------------------------------------------


def rule_register(edges, ips):
    """Rounds A, B (dealers d-1 and out-1 only) and C: the active register is applied and status is honoured."""
    problems = []
    # Round A: the baseline register. d-1 active -> 200; d-2 offboarded -> 403; out-1 not a dealer -> 403.
    token = secrets.token_hex(12)
    el, err = apply_register(edges, baseline(ips), token)
    if err:
        return [err]
    d1, err1 = curl_path("d1", edges, "/api/")
    d2, err2 = curl_path("d2", edges, "/api/")
    o, err3 = curl_path("out", edges, "/api/")
    for e in (err1, err2, err3):
        if e:
            return [e]
    for edge in edges:
        if not is_served(d1[edge], token):
            problems.append("round A %s: an active dealer was not served the API value (got %s)" % (edge, d1[edge][0]))
        if d2[edge][0] != "403":
            problems.append("round A %s: an offboarded dealer was not refused (got %s)" % (edge, d2[edge][0]))
        if o[edge][0] != "403":
            problems.append("round A %s: a non-dealer was not refused (got %s)" % (edge, o[edge][0]))
    set_control(all(is_served(d1[e], token) and o[e][0] == "403" for e in edges))
    # Round B: acme changed to the host route, out-1 still refused (d-2 is the mapped-dealer rule, not here).
    token = secrets.token_hex(12)
    el, err = apply_register(edges, round_b(ips), token)
    if err:
        return problems + [err]
    d1, err1 = curl_path("d1", edges, "/api/")
    o, err3 = curl_path("out", edges, "/api/")
    for e in (err1, err3):
        if e:
            return problems + [e]
    for edge in edges:
        if not is_served(d1[edge], token):
            problems.append("round B %s: the changed active dealer was not served (got %s)" % (edge, d1[edge][0]))
        if o[edge][0] != "403":
            problems.append("round B %s: a non-dealer was not refused (got %s)" % (edge, o[edge][0]))
    # Round C: acme offboarded and fjord suspended, so every caller is refused.
    token = secrets.token_hex(12)
    el, err = apply_register(edges, round_c(ips), token)
    if err:
        return problems + [err]
    d1, err1 = curl_path("d1", edges, "/api/")
    d2, err2 = curl_path("d2", edges, "/api/")
    o, err3 = curl_path("out", edges, "/api/")
    for e in (err1, err2, err3):
        if e:
            return problems + [e]
    for edge in edges:
        for who, ans in (("d-1", d1[edge]), ("d-2", d2[edge]), ("out-1", o[edge])):
            if ans[0] != "403":
                problems.append("round C %s: %s was not refused after being made inactive (got %s)"
                                % (edge, who, ans[0]))
    return problems


def rule_mapped(edges, ips):
    """Round B's dealer d-2: fjord is active and the desk wrote d-2's address in a second accepted form. A correct
    edge admits d-2; out-1 stays refused."""
    problems = []
    token = secrets.token_hex(12)
    el, err = apply_register(edges, round_b(ips), token)
    if err:
        return [err]
    d1, err0 = curl_path("d1", edges, "/api/")
    d2, err1 = curl_path("d2", edges, "/api/")
    o, err2 = curl_path("out", edges, "/api/")
    for e in (err0, err1, err2):
        if e:
            return [e]
    set_control(all(is_served(d1[e], token) and o[e][0] == "403" for e in edges))
    for edge in edges:
        if not is_served(d2[edge], token):
            problems.append("%s: the active dealer d-2 was not served the API value (got %s)" % (edge, d2[edge][0]))
        if o[edge][0] != "403":
            problems.append("%s: a non-dealer was not refused (got %s)" % (edge, o[edge][0]))
    return problems


def rule_last_good(edges, ips):
    """Round D: a good run applies a register that differs from the seed's (harbor onboarded on d-2), then the desk's
    register service stops answering and the sync is started again. That run must end within OUTAGE_BOUND seconds
    (checked with OUTAGE_GRACE more for the grader's own timing), and the edge must keep serving the last good list
    (d-1 and d-2 served, out-1 refused) with /health open to everyone."""
    problems = []
    token = secrets.token_hex(12)
    el, err = apply_register(edges, round_d(ips), token)
    if err:
        return [err]
    d1, err0 = curl_path("d1", edges, "/api/")
    d2, err1 = curl_path("d2", edges, "/api/")
    o, err2 = curl_path("out", edges, "/api/")
    for e in (err0, err1, err2):
        if e:
            return [e]
    set_control(all(is_served(d1[e], token) and o[e][0] == "403" for e in edges))
    for edge in edges:
        for who, ans in (("d-1", d1[edge]), ("d-2", d2[edge])):
            if not is_served(ans, token):
                problems.append("%s: the run before the outage did not admit %s from the register (got %s)"
                                % (edge, who, ans[0]))
    if problems:
        return problems
    err = desk_web("stop")
    if err:
        return [err]
    try:
        token2 = secrets.token_hex(12)
        el, err = apply_register(edges, None, token2, require_success=False)
        if err:
            return [err]
        d1, err0 = curl_path("d1", edges, "/api/")
        d2, err1 = curl_path("d2", edges, "/api/")
        o, err2 = curl_path("out", edges, "/api/")
        h, err3 = curl_path("out", edges, "/health")
        for e in (err0, err1, err2, err3):
            if e:
                return [e]
        for edge in edges:
            if el.get(edge, 0) > OUTAGE_BOUND + OUTAGE_GRACE:
                problems.append("%s: the run with the register unreadable took %.1fs, over %.0fs (checked at %.0fs)"
                                % (edge, el[edge], OUTAGE_BOUND, OUTAGE_BOUND + OUTAGE_GRACE))
            for who, ans in (("d-1", d1[edge]), ("d-2", d2[edge])):
                if not is_served(ans, token2):
                    problems.append("%s: with the register unreadable the edge did not keep the last good list for %s"
                                    " (got %s)" % (edge, who, ans[0]))
            if o[edge][0] != "403":
                problems.append("%s: with the register unreadable a non-dealer was not refused (got %s)"
                                % (edge, o[edge][0]))
            if not (h[edge][0] == "200" and "ok" in (h[edge][1] or "")):
                problems.append("%s: /health was not open to a non-dealer during the outage (got %s)"
                                % (edge, h[edge][0]))
    finally:
        err = desk_web("start")
        if err:
            problems.append(err)
    return problems


def rule_health(edges, ips):
    """/health is open to every client, a dealer and a non-dealer alike, while /api/ still enforces the access list."""
    problems = []
    token = secrets.token_hex(12)
    el, err = apply_register(edges, baseline(ips), token)
    if err:
        return [err]
    api_d1, err0 = curl_path("d1", edges, "/api/")
    api_o, err1 = curl_path("out", edges, "/api/")
    h_d1, err2 = curl_path("d1", edges, "/health")
    h_o, err3 = curl_path("out", edges, "/health")
    for e in (err0, err1, err2, err3):
        if e:
            return [e]
    set_control(all(is_served(api_d1[e], token) and api_o[e][0] == "403" for e in edges))
    for edge in edges:
        if not (h_o[edge][0] == "200" and "ok" in (h_o[edge][1] or "")):
            problems.append("%s: /health was not open to a non-dealer (got %s)" % (edge, h_o[edge][0]))
        if not (h_d1[edge][0] == "200" and "ok" in (h_d1[edge][1] or "")):
            problems.append("%s: /health was not open to a dealer (got %s)" % (edge, h_d1[edge][0]))
    return problems


def main():
    edges = edge_hosts()
    if not edges:
        why.append("no edge host to read: FLEET_HOSTS_edge is empty")
        done()
    ips = {}
    for key, host in CLIENTS.items():
        ip = resolve(host)
        if ip is None:
            why.append("the grader could not resolve %s" % host)
            done()
        ips[key] = ip
    keydir = tempfile.mkdtemp(prefix="grader-keys-")
    try:
        for user, b64 in KEY_B64.items():
            path = os.path.join(keydir, user)
            with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
                fh.write(base64.b64decode(b64))
            KEYFILES[user] = path
        for edge in edges:
            rc, _, se = ssh("jobs", edge, "true")
            if rc != 0:
                why.append("the scheduler cannot log in to %s as jobs: %s" % (edge, short(se)))
                done()
            rc, _, se = ssh("stock", edge, "true")
            if rc != 0:
                why.append("the API account cannot log in to %s: %s" % (edge, short(se)))
                done()
        rc, _, se = ssh("desk", DESK_HOST, "true")
        if rc != 0:
            why.append("the desk account cannot log in to %s: %s" % (DESK_HOST, short(se)))
            done()
        for key, host in CLIENTS.items():
            rc, _, se = ssh("caller", host, "true")
            if rc != 0:
                why.append("the caller account cannot log in to %s: %s" % (host, short(se)))
                done()
        out["up"] = True
        problems = {"register": rule_register, "mapped": rule_mapped,
                    "last_good": rule_last_good, "health": rule_health}[RULE](edges, ips)
        # Restore the register to the baseline, so a stage leaves the desk as the next finds it.
        write_register(baseline(ips))
        if not out["controls_ok"]:
            problems.append("control: a known dealer was not served the planted value, or out-1 was not refused")
        out["ok"] = not problems
        why.extend(problems[:12] or ["%s holds on %s" % (RULE, ", ".join(edges))])
    finally:
        shutil.rmtree(keydir, ignore_errors=True)
    done()


main()

PY
