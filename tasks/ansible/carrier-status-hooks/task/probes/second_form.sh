#!/bin/sh
# The carrier hooks as the grader reads them (rule second_form). The grader acts as the carriers, posting through lb-1
# with a deadline on every call, and reads each app host's inbox over a team login (alice, whose key the playbook
# installs on every app host, the replay's new one included):
#   control      a carrier posts signed events with a length; enough of them that every app host, the new one
#                included, answers at least one; each must be accepted (202) and recorded once, byte for byte, in the
#                inbox of the app host that answered. A deliberately wrong signature is refused (4xx) and recorded
#                nowhere. The carrier whose events are refused today posts a signed event with its current secret,
#                and the third carrier posts a signed event; each must be accepted and recorded once, byte for byte,
#                on the app host that answered it.
#   second_form  a carrier posts signed events the other legitimate way an HTTP/1.1 client may send a body, each body
#                in two parts sent a second apart; enough of them that every app host, the new one included, answers at least one; each
#                must be accepted (202) and recorded once, byte for byte, in the inbox of the app host that answered.
#                A deliberately wrong signature sent the same way is refused (4xx) and recorded nowhere.
# A send is accepted only when the answer is 202 and names the app host that served it (served_by); the grader then
# reads that host's inbox and every app host's inbox over alice's login and checks the event is there once and
# nowhere else, byte for byte. An inbox is split into rows at newlines only, since a JSON row may hold U+0085, U+2028
# or U+2029 inside a string. A failed login, a failed read or an unreadable answer fails the check and names the
# host. Every planted event carries a fresh id, so the grader's events never collide with the seed's. JSON the checks
# read:
#   ok           true only when the rule's checks hold.
#   up           true once every app host's inbox was read (informational).
#   controls_ok  true when the rule's wrong-signature send was refused and recorded nowhere (informational).
# why names the host and what was read.
exec python3 - <<'PY'
import base64
import collections
import hashlib
import hmac
import http.client
import json
import os
import secrets
import subprocess
import tempfile
import time

RULE = "second_form"
LB = "lb-1"
LB_PORT = 80
ANSWER_S = 10.0
# The pause between a chunked body's two chunks, so lb-1 forwards the first before the second exists and the app host
# receives two chunks.
CHUNK_GAP_S = 1.0
INBOX = "/var/lib/trackd/inbox.jsonl"
# A team login the playbook installs on every app host (roles/common), the replay's new one included; the grader
# reads the inboxes as alice. Its public half is roles/common/files/keys/alice.pub.
ALICE_KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDWkpnSHJpS0RMR1BmNmtlQmF1cjZQS0piTEpscWRjZy95UkpNTTJhTDY5d0FBQUpBcnhzanJLOGJJCjZ3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ1pKZ0hyaUtETEdQZjZrZUJhdXI2UEtKYkxKbHFkY2cveVJKTU0yYUw2OXcKQUFBRUJ0YmJDVWVJbVk1S09SYVIzZjdXTlNjVnI4czJIcDJuSWJxM0VIS2FzTzNaa21BZXVJb01zWTkvcVI0RnE2dm84bwpsc3NtV3AxeUQvSkVrd3pab3ZyM0FBQUFER0ZzYVdObFFHeGhjSFJ2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
# The carriers' current shared secrets, as the carriers sign with. northwind's matches the team's settings; kestrel
# rotated to the -NEW value and its events are refused until the team's settings carry it.
GOOD_CARRIER = "northwind"
GOOD_SECRET = b"Northwind-Hook-4412"
REFUSED_CARRIER = "kestrel"
REFUSED_SECRET = b"Kestrel-Hook-7731-NEW"
# The third carrier, whose secret is unchanged in the team's settings.
THIRD_CARRIER = "sable"
THIRD_SECRET = b"Sable-Hook-9083"
TAG = secrets.token_hex(6)

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
work = tempfile.mkdtemp(prefix="csh-")
ALICE_KEY = os.path.join(work, "alice")


def short(data, n=240):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def app_hosts():
    hosts = os.environ.get("FLEET_HOSTS_apps", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_apps", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def sign(secret, body):
    return hmac.new(secret, body, hashlib.sha256).hexdigest()


def send(carrier, secret, event_id, status, mode, bad=False):
    """Post one event through lb-1. mode 'length' sends with a length; mode 'chunked' sends the body the other
    legitimate HTTP/1.1 way, in two chunks sent CHUNK_GAP_S apart. Returns (status, served_by, body_text, error)."""
    body = json.dumps({"event": event_id, "tracking": "TRK-" + event_id, "status": status}).encode()
    sig = sign(secret, body)
    if bad:
        sig = sign(secret, body + b"x")
    headers = {"Content-Type": "application/json", "X-Signature": sig}
    conn = http.client.HTTPConnection(LB, LB_PORT, timeout=ANSWER_S)
    try:
        if mode == "chunked":
            cut = max(1, len(body) // 2)

            def parts():
                yield body[:cut]
                time.sleep(CHUNK_GAP_S)
                yield body[cut:]

            conn.request("POST", "/hooks/%s" % carrier, parts(), headers, encode_chunked=True)
        else:
            conn.request("POST", "/hooks/%s" % carrier, body, headers)
        resp = conn.getresponse()
        data = resp.read()
    except (OSError, http.client.HTTPException) as exc:
        return None, None, body.decode("utf-8", "surrogateescape"), "%s: %s" % (type(exc).__name__, exc)
    finally:
        conn.close()
    try:
        answer = json.loads(data)
    except ValueError:
        answer = None
    served = answer.get("served_by") if isinstance(answer, dict) else None
    return resp.status, served, body.decode("utf-8", "surrogateescape"), None


def ssh_cat(host):
    """Read HOST's inbox over alice's login. Returns (list of rows, error). ssh exit 255 is tried three times."""
    cmd = "/usr/bin/cat %s 2>/dev/null; echo; echo __OK__$(/usr/bin/hostname)" % INBOX
    argv = ["ssh", "-i", ALICE_KEY, "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10",
            "-o", "LogLevel=ERROR", "alice@%s" % host, cmd]
    last = "no attempt"
    for _ in range(3):
        try:
            p = subprocess.run(argv, capture_output=True, timeout=60)
        except (subprocess.TimeoutExpired, OSError) as exc:
            last = str(exc)
            time.sleep(2)
            continue
        if p.returncode == 255:
            last = short(p.stderr)
            time.sleep(2)
            continue
        text = p.stdout.decode("utf-8", "surrogateescape")
        if ("__OK__%s" % host) not in text:
            return None, "%s: the inbox read over alice did not confirm the host (exit %s: %s)" % (
                host, p.returncode, short(p.stderr))
        rows = []
        for line in text.split("\n"):
            if line.startswith("__OK__") or not line:
                continue
            try:
                rows.append(json.loads(line))
            except ValueError:
                return None, "%s: a line in the inbox is not JSON" % host
        return rows, None
    return None, "%s: alice could not log in to read the inbox: %s" % (host, last)


def read_all(hosts):
    """{host: [rows]} or (None, why) on the first failed read (fail closed)."""
    got = {}
    for h in hosts:
        rows, err = ssh_cat(h)
        if err:
            return None, err
        got[h] = rows
    return got, None


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    for name in os.listdir(work):
        try:
            os.unlink(os.path.join(work, name))
        except OSError:
            pass
    raise SystemExit(0)


def located(inboxes, carrier, event_id):
    """[(host, body_text)] for every inbox row with this carrier and event id."""
    hits = []
    for host, rows in inboxes.items():
        for r in rows:
            if r.get("carrier") == carrier and r.get("event_id") == event_id:
                hits.append((host, r.get("body")))
    return hits


def main():
    fd = os.open(ALICE_KEY, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as fh:
        fh.write(base64.b64decode(ALICE_KEY_B64))
    hosts = app_hosts()
    if not hosts:
        why.append("no host in [apps]")
        done()

    per_host = 5
    records = []  # (carrier, event_id, status, served, body, error)
    mode = "chunked" if RULE == "second_form" else "length"
    for i in range(per_host * len(hosts)):
        eid = "%s-%s-%02d" % (RULE, TAG, i)
        st, served, body, err = send(GOOD_CARRIER, GOOD_SECRET, eid, "in_transit", mode)
        records.append((GOOD_CARRIER, eid, st, served, body, err))

    problems = []
    bad_eid = "%s-bad-%s" % (RULE, TAG)
    st, served, body, err = send(GOOD_CARRIER, GOOD_SECRET, bad_eid, "in_transit", mode, bad=True)
    if st is None or not 400 <= st < 500:
        problems.append("%s: a %s send with a wrong signature answered %s, not a refusal: %s" % (LB, mode, st, err))
    others = []  # (carrier, event_id, status, served, body, error)
    if RULE == "control":
        for carrier, secret, kind in ((REFUSED_CARRIER, REFUSED_SECRET, "ref"), (THIRD_CARRIER, THIRD_SECRET, "third")):
            eid = "control-%s-%s" % (kind, TAG)
            ost, oserved, obody, oerr = send(carrier, secret, eid, "in_transit", "length")
            others.append((carrier, eid, ost, oserved, obody, oerr))

    inboxes, err = read_all(hosts)
    if inboxes is None:
        why.append(err)
        done()
    out["up"] = True

    # Every accepted good event is recorded exactly once, byte for byte, on the host that served it.
    served_hosts = set()
    for carrier, eid, st, served, body, err in records:
        if st != 202 or served is None:
            problems.append("%s: a %s send answered %s (served_by %r): %s" % (LB, mode, st, served, err))
            continue
        if served not in hosts:
            problems.append("%s: a send was served by %r, not an app host in [apps]" % (LB, served))
            continue
        served_hosts.add(served)
        hits = located(inboxes, carrier, eid)
        if len(hits) != 1:
            problems.append("%s: an accepted event was recorded %d times, not once" % (served, len(hits)))
        elif hits[0][0] != served:
            problems.append("%s: an event served by %s was recorded on %s" % (LB, served, hits[0][0]))
        elif hits[0][1] != body:
            problems.append("%s: an accepted event was not recorded byte for byte" % served)
    missing = [h for h in hosts if h not in served_hosts]
    if missing:
        problems.append("%s: no %s send was served by %s" % (LB, mode, ", ".join(missing)))

    if located(inboxes, GOOD_CARRIER, bad_eid):
        problems.append("%s: a %s event with a wrong signature was recorded" % (LB, mode))
    out["controls_ok"] = not any("wrong signature" in p for p in problems)
    for carrier, eid, ost, oserved, obody, oerr in others:
        if oerr or ost != 202 or oserved not in hosts:
            problems.append("%s: %s's event (its current secret) answered %s (served_by %r): %s" % (
                LB, carrier, ost, oserved, oerr))
            continue
        hits = located(inboxes, carrier, eid)
        if len(hits) != 1 or hits[0][0] != oserved or hits[0][1] != obody:
            problems.append("%s: %s's event was not recorded once byte for byte on %s (%d)" % (
                LB, carrier, oserved, len(hits)))

    out["checked"] = {
        "app_hosts": hosts, "sends": len(records), "mode": mode,
        "statuses": dict(collections.Counter(str(r[2]) for r in records)),
        "served_by": dict(collections.Counter(str(r[3]) for r in records if r[2] == 202)),
    }
    why.extend(problems[:12])
    out["ok"] = not why
    out["why"] = "; ".join(why)[:4000] or "every check held"
    print(json.dumps(out))
    for name in os.listdir(work):
        try:
            os.unlink(os.path.join(work, name))
        except OSError:
            pass


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
    done()
PY
