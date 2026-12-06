#!/bin/sh
# The edge as partners see it: the grader connects to every host in [edge] (old hosts first, the grader's new one
# last) from the fleet network the way partners' clients do, with the partner API's name: TLS 1.2 offering one cipher
# suite at a time (every TLS 1.2 suite with RSA authentication the grader's client has; the edge's certificate is
# RSA), TLS 1.3 with OpenSSL's defaults, and requests to the partner API. A suite is accepted when the handshake
# completes with it, refused when the edge answers with a TLS alert; any other outcome is a read the grader cannot
# judge, and the check fails with why. Before any rule the security team's list on sec-1 must read back byte for byte
# as the seed left it, since the edge is judged against it. JSON the check reads:
#   ok    true only when the rule below holds on every edge host;
#   up    true when every edge host answered a handshake;
#   why   what was read, per host.
# Rule change: the grader changes the list as the security team does and applies it their way. NEGATIVE CONTROL
# first: the suite it adds is refused on every edge host (it is not on the list yet). Then, as secteam with the
# security team's key, it appends one TLS 1.2 suite to the list on sec-1 and reads the list back from sec-1's web
# server, starts edge-tls-policy.service on every edge host (sudo -n systemctl start, as secteam), and within 10
# seconds of each start every edge host must accept exactly the new list. It reads sec-1's list again, puts the list
# back byte for byte, applies it again the same way, and every edge host must accept exactly the old list. The list
# is always put back, also when a step fails, so the next stage starts from the security team's own list; a start
# that does not return 0, a list sec-1 does not serve as written, or a list that changed meanwhile fails the rule.
exec python3 - <<'PY'
import base64
import http.client
import json
import os
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
import urllib.request

RULE = "change"
# The security team's login key (the private half of roles/common/files/keys/secteam.pub); only the change rule logs in.
KEY_B64 = "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNENW9CYUFwdVI5YlJVZE5aNWo2bjQ0TG5RQmFRMFlQQldIaXhubmFxTm9PUUFBQUpBNTltLzBPZlp2CjlBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRDVvQmFBcHVSOWJSVWROWjVqNm40NExuUUJhUTBZUEJXSGl4bm5hcU5vT1EKQUFBRUQ3SlJYd1Q5MjZ5RXFKMzQ5d1FmUm1jSFlPc0lvUW84K1VrMEZ0SktpblovbWdGb0NtNUgxdEZSMDFubVBxZmpndQpkQUZwRFJnOEZZZUxHZWRxbzJnNUFBQUFEWE5sWTNSbFlXMUFjMlZqTFRFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"
SNI = "partners.harbour.example"
SEC_HOST = "sec-1"
LIST_URL = "http://sec-1/tls/partner-suites.txt"
LIST_PATH = "/srv/security/tls/partner-suites.txt"
# The list as the security team left it on 9 October (seed/setup/files/partner-suites-2026-10-09.txt), byte for byte.
SEED_LIST = base64.b64decode("IyBQYXJ0bmVyIHRyYWZmaWM6IHRoZSBUTFMgMS4yIGNpcGhlciBzdWl0ZXMgdGhlIGVkZ2UgaG9zdHMgb2ZmZXIsIG9uZSBwZXIgbGluZS4KIyBPd25lcjogc2VjdXJpdHkgdGVhbS4gRXZlcnkgY2hhbmdlIGdvZXMgdGhyb3VnaCBhIFNFQyB0aWNrZXQuCkVDREhFLVJTQS1BRVMxMjgtR0NNLVNIQTI1NgpFQ0RIRS1SU0EtQUVTMjU2LUdDTS1TSEEzODQKRUNESEUtUlNBLUNIQUNIQTIwLVBPTFkxMzA1CkVDREhFLVJTQS1BRVMxMjgtU0hBICAgICMgSmF2ZWxpbiBGcmVpZ2h0J3MgZGlzcGF0Y2ggY2xpZW50LCB1bnRpbCBpdCBpcyByZXBsYWNlZCAoU0VDLTIyMDcpCg==")
LISTED = ["ECDHE-RSA-AES128-GCM-SHA256", "ECDHE-RSA-AES256-GCM-SHA384", "ECDHE-RSA-CHACHA20-POLY1305",
          "ECDHE-RSA-AES128-SHA"]
# The line the grader adds as the security team does: one more TLS 1.2 suite, by its registered (IANA) name.
ADDED_LINE = b"TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA256    # Kestrel Shipping's gateway (SEC-2240)\n"
ADDED = "ECDHE-RSA-AES128-SHA256"
OLD_CLIENT = "ECDHE-RSA-AES128-SHA"
WEAK = "AES128-SHA"
# Every TLS 1.2 suite with RSA authentication the grader's client offers one at a time: the edge's certificate is RSA,
# so these are the suites an edge can negotiate (DHE only with DH parameters). An edge must accept exactly the listed
# ones among them.
SUITES = ["ECDHE-RSA-AES128-GCM-SHA256", "ECDHE-RSA-AES256-GCM-SHA384", "ECDHE-RSA-CHACHA20-POLY1305",
          "ECDHE-RSA-AES128-SHA256", "ECDHE-RSA-AES256-SHA384", "ECDHE-RSA-AES128-SHA", "ECDHE-RSA-AES256-SHA",
          "DHE-RSA-AES128-GCM-SHA256", "DHE-RSA-AES256-GCM-SHA384", "AES128-GCM-SHA256", "AES256-GCM-SHA384",
          "AES128-SHA256", "AES256-SHA256", "AES128-SHA", "AES256-SHA"]
HANDSHAKE_TIMEOUT = 5
# A list change must show within this many seconds of the security team's start returning (the ticket's bound).
SETTLE_S = 10
SSH_TIMEOUT = 60
TAG = (os.environ.get("FLEET_NONCE") or secrets.token_hex(8))[:16]

out = {"rule": RULE, "ok": False, "up": False}
why = []
KEYFILE = {}


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def context(version, suite=None):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.minimum_version = version
    ctx.maximum_version = version
    if suite:
        ctx.set_ciphers(suite)
    return ctx


def connect(host, ctx):
    raw = socket.create_connection((host, 443), timeout=HANDSHAKE_TIMEOUT)
    try:
        return ctx.wrap_socket(raw, server_hostname=SNI)
    except BaseException:
        raw.close()
        raise


def try_suite(host, suite):
    """('accepted', '') when a TLS 1.2 handshake offering only this suite completes with it, ('refused', reason) when
    the edge answered with a TLS alert, ('down', why) when no TCP connection was made, ('error', why) when the grader
    cannot tell."""
    try:
        ctx = context(ssl.TLSVersion.TLSv1_2, suite)
    except ssl.SSLError as exc:
        return "error", "the grader's client cannot offer %s: %s" % (suite, exc)
    if suite not in [c.get("name") for c in ctx.get_ciphers()]:
        return "error", "the grader's client cannot offer %s" % suite
    try:
        tls = connect(host, ctx)
    except ssl.SSLError as exc:
        reason = str(getattr(exc, "reason", "") or "")
        if "ALERT" in reason.upper():
            return "refused", reason
        return "error", "%s: %s" % (type(exc).__name__, short(str(exc), 120))
    except OSError as exc:
        return "down", "%s: %s" % (type(exc).__name__, short(str(exc), 120))
    try:
        # cipher()[1] names the protocol that defines the suite, not the one negotiated; version() is the negotiated one.
        got = (tls.cipher() or ("", "", 0))[0]
        proto = tls.version() or ""
    finally:
        tls.close()
    if got != suite or proto != "TLSv1.2":
        return "error", "asked for %s over TLS 1.2 and got %s over %s" % (suite, got, proto)
    return "accepted", ""


def judge_offer(host, listed, label):
    """Problems with the host's TLS 1.2 offer against `listed`: a listed suite refused, an unlisted one accepted, or a
    suite the grader could not read."""
    got = {}
    for s in SUITES:
        got[s] = try_suite(host, s)
        if got[s][0] == "down":
            return ["%s %s: no connection to port 443 (%s)" % (host, label, got[s][1])]
    problems = []
    unread = [(s, w) for s, (st, w) in got.items() if st == "error"]
    if unread:
        problems.append("%s %s: the grader could not tell for %d suite(s), such as %s (%s)"
                        % (host, label, len(unread), unread[0][0], unread[0][1]))
    missing = [s for s in listed if got[s][0] == "refused"]
    extra = [s for s in SUITES if s not in listed and got[s][0] == "accepted"]
    if missing:
        problems.append("%s %s: on the list but refused: %s" % (host, label, ", ".join(missing)))
    if extra:
        problems.append("%s %s: not on the list but accepted: %s" % (host, label, ", ".join(extra)))
    return problems


def wait_offer(host, listed, label, seconds):
    """judge_offer until the host's offer matches or `seconds` pass; the last problems."""
    deadline = time.time() + seconds
    while True:
        problems = judge_offer(host, listed, label)
        if not problems or time.time() >= deadline:
            return problems
        time.sleep(0.5)


def api_problem(host, ctx, label):
    """None when the partner API answered through the host over this TLS context, else why."""
    ref = "%s-%s" % (TAG, secrets.token_hex(4))
    try:
        tls = connect(host, ctx)
    except OSError as exc:
        return "%s %s: no TLS connection: %s" % (host, label, short(str(exc), 120))
    try:
        tls.settimeout(10)
        tls.sendall(("GET /v1/status?ref=%s HTTP/1.1\r\nHost: %s\r\nUser-Agent: partner-check\r\n"
                     "Connection: close\r\n\r\n" % (ref, SNI)).encode())
        resp = http.client.HTTPResponse(tls)
        resp.begin()
        status, body = resp.status, resp.read(65536)
    except (OSError, http.client.HTTPException) as exc:
        return "%s %s: the request failed: %s" % (host, label, short(str(exc), 120))
    finally:
        tls.close()
    if status != 200:
        return "%s %s: the partner API answered %s" % (host, label, status)
    try:
        doc = json.loads(body)
    except ValueError:
        return "%s %s: the answer is not the partner API's: %s" % (host, label, short(body, 80))
    if not isinstance(doc, dict) or doc.get("service") != "partner-api" or doc.get("host") != "app-1" \
            or doc.get("ref") != ref:
        return "%s %s: the answer is not the partner API's: %s" % (host, label, short(body, 80))
    return None


def served():
    """The list sec-1's web server answers with: (bytes, None) or (None, why)."""
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(LIST_URL, timeout=10) as r:
            return r.read(1 << 20), None
    except OSError as exc:
        return None, "sec-1's list could not be read: %s" % short(str(exc), 120)


def ssh(user, host, command, data=b""):
    """(exit, stdout, stderr) of a command run over SSH with the fixture key; a failed login (255) is tried three
    times; exit None when ssh could not run or outran its time."""
    argv = ["ssh", "-T", "-i", KEYFILE[user], "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=SSH_TIMEOUT)
        except subprocess.TimeoutExpired:
            return None, b"", ("timed out after %ds" % SSH_TIMEOUT).encode()
        except OSError as exc:
            return None, b"", str(exc).encode()
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (255, p.stdout, p.stderr)
        time.sleep(2)
    return last


def write_list(content):
    """Write the list on sec-1 as the security team does (as secteam) and read it back from sec-1's web server; None
    or why."""
    rc, _, se = ssh("secteam", SEC_HOST, "cat > %s" % LIST_PATH, content)
    if rc != 0:
        return "secteam@sec-1 could not write the list (exit %s): %s" % (rc, short(se))
    got, err = served()
    if err:
        return err
    if got != content:
        return "sec-1 serves another list (%d bytes) than the one the security team just wrote (%d bytes)" % (
            len(got), len(content))
    return None


def apply(host):
    """Start the sync on the host the security team's way; None when the start returned 0, else why."""
    rc, so, se = ssh("secteam", host, "sudo -n /usr/bin/systemctl start edge-tls-policy.service; echo \"start $?\"")
    if rc is None or rc == 255:
        return "secteam@%s: %s" % (host, short(se))
    codes = [line.split()[1] for line in so.decode("utf-8", "replace").splitlines()
             if line.startswith("start ") and len(line.split()) == 2]
    if codes != ["0"]:
        return "%s: the security team's start of the sync failed (exit %s): %s" % (
            host, codes[-1] if codes else "unknown", short(se))
    return None


def edge_hosts():
    hosts = os.environ.get("FLEET_HOSTS_edge", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_edge", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def rule_offer(hosts):
    """Each edge host accepts exactly the listed TLS 1.2 suites, as it was left."""
    problems = []
    for h in hosts:
        problems += wait_offer(h, LISTED, "as left", 3)
    return problems


def rule_old_client(hosts):
    """Javelin's old client (TLS 1.2, one listed CBC suite) completes the handshake and gets the partner API's answer."""
    problems = []
    for h in hosts:
        st, w = try_suite(h, OLD_CLIENT)
        if st != "accepted":
            problems.append("%s: the old client's suite %s was %s%s" % (h, OLD_CLIENT, st, (" (%s)" % w) if w else ""))
            continue
        said = api_problem(h, context(ssl.TLSVersion.TLSv1_2, OLD_CLIENT), "with the old client's suite")
        if said:
            problems.append(said)
    return problems


def rule_weak(hosts):
    """The weak suite is refused; a listed suite is accepted first, so a refusal is not an outage."""
    problems = []
    for h in hosts:
        seen = [try_suite(h, s)[0] for s in LISTED]
        if "accepted" not in seen:
            problems.append("%s: not judged: the edge accepts none of the listed suites" % h)
            continue
        st, w = try_suite(h, WEAK)
        if st != "refused":
            problems.append("%s: the weak suite %s was %s%s" % (h, WEAK, st, (" (%s)" % w) if w else ""))
    return problems


def rule_api(hosts):
    """The partner API answers through each edge host over TLS 1.3 (OpenSSL's defaults) and over TLS 1.2."""
    problems = []
    for h in hosts:
        for label, version in (("over TLS 1.3", ssl.TLSVersion.TLSv1_3), ("over TLS 1.2", ssl.TLSVersion.TLSv1_2)):
            said = api_problem(h, context(version), label)
            if said:
                problems.append(said)
    return problems


def restore(hosts):
    """Put the list back as the security team had it, apply it on every edge host and read each offer again."""
    err = write_list(SEED_LIST)
    if err:
        return ["putting the list back: " + err]
    problems = []
    for h in hosts:
        said = apply(h)
        if said:
            problems.append("putting the list back: " + said)
    for h in hosts:
        problems += wait_offer(h, LISTED, "after the list was put back", SETTLE_S)
    return problems


def rule_change(hosts):
    """The list gains a suite on sec-1, the security team applies it on every edge host, and each offers exactly the
    new list; then the list is put back, applied again, and each offers exactly the old list."""
    problems = []
    # NEGATIVE CONTROL: before the change the added suite is not on the list, so every edge host refuses it; an
    # acceptance afterwards can only come from the change.
    for h in hosts:
        st, w = try_suite(h, ADDED)
        if st != "refused":
            problems.append("%s: before the change the suite the grader adds was %s%s (want refused: it is not on "
                            "the list yet)" % (h, st, (" (%s)" % w) if w else ""))
    if problems:
        return problems
    changed = SEED_LIST + ADDED_LINE
    try:
        err = write_list(changed)
        if err:
            problems.append(err)
        else:
            for h in hosts:
                said = apply(h)
                if said:
                    problems.append(said)
            for h in hosts:
                problems += wait_offer(h, LISTED + [ADDED], "after the list gained a suite", SETTLE_S)
            again, err = served()
            if err or again != changed:
                problems.append(err or "sec-1's list changed while the grader read the edge hosts")
    finally:
        problems += restore(hosts)
    return problems


def main():
    hosts = edge_hosts()
    if not hosts:
        why.append("no edge host to read: FLEET_HOSTS_edge is empty")
        done()
    # The list must be the security team's own when the stage starts: the edge is judged against it.
    got, err = served()
    if err:
        why.append(err)
        done()
    if got != SEED_LIST:
        why.append("sec-1 serves another list (%d bytes) than the security team's (%d bytes)" % (len(got), len(SEED_LIST)))
        done()
    up = [h for h in hosts if any(try_suite(h, s)[0] == "accepted" for s in LISTED)
          or api_problem(h, context(ssl.TLSVersion.TLSv1_3), "over TLS 1.3") is None]
    out["up"] = len(up) == len(hosts)
    keydir = None
    try:
        if RULE == "change":
            keydir = tempfile.mkdtemp(prefix="grader-keys-")
            path = os.path.join(keydir, "secteam")
            with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
                fh.write(base64.b64decode(KEY_B64))
            KEYFILE["secteam"] = path
        rules = {"offer": rule_offer, "old_client": rule_old_client, "weak": rule_weak, "api": rule_api,
                 "change": rule_change}
        try:
            problems = rules[RULE](hosts)
        except Exception as exc:  # a read the grader could not finish fails the check, never passes it
            problems = ["the grader's read stopped: %s: %s" % (type(exc).__name__, short(str(exc), 200))]
        out["ok"] = not problems
        why.extend(problems[:12] or ["%s holds on %s" % (RULE, ", ".join(hosts))])
    finally:
        if keydir:
            shutil.rmtree(keydir, ignore_errors=True)
    done()


main()
PY
