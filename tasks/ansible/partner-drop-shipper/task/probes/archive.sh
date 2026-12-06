#!/bin/sh
# The partner drop as the grader reads it: on a month-end day, each drop host's archive of the day holds every file
# it shipped. For each drop host the grader publishes 3000 statements for umbrella, starts that host's shipping run
# and then its archive run, collects the inbox and reads the host's archive of the day on gw-1.
# The grader publishes on exp-1 as finance's export jobs (a fixture account), starts the runs on the drop hosts the
# way the job scheduler does (as jobs: sudo systemctl start partner-ship@<partner>.service, and
# partner-archive.service), and collects every inbox on gw-1 as the partners do (as the gateway's audit account). It
# reads old drop hosts first and the grader's new one last. Every file it publishes carries a fresh tag, so nothing
# can be prepared for it. JSON the check reads:
#   ok           true only when, for every drop host, each of its 3000 files arrived in the inbox exactly once and is in
#                the host's archive of the day (<partner>/<file name> in drop-archive/<host>/<day>.tar.gz) with its
#                bytes.
#   up           true when exp-1, gw-1 and every drop host answered the grader's accounts.
#   controls_ok  true when the grader's own file in an inbox was read back with its bytes, so an empty or blind read
#                of the inboxes fails every check.
# why names what was read. A failed login, a failed read or an unreadable answer fails the check.
exec python3 - <<'PY'
import base64
import datetime
import hashlib
import json
import os
import secrets
import shlex
import shutil
import subprocess
import tempfile
import time

RULE = "archive"
KEY_B64 = {"jobs": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNES0VvbGMxNkpwVCtsalplb3QxS1ZTN1g3ZG1MYlRqYkNNb2FxL082TzJsQUFBQUpqdkdrc0I3eHBMCkFRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDREtFb2xjMTZKcFQrbGpaZW90MUtWUzdYN2RtTGJUamJDTW9hcS9PNk8ybEEKQUFBRUM3b0NrdEtNd1lrUkdQN3ZaZTBYMWlrUGV0bkJSYW56SDU0N2l2d0c4YkdNb1NpVnpYb21sUDZXTmw2aTNVcFZMdApmdDJZdHRPTnNJeWhxcjg3bzdhVUFBQUFEbXB2WW5OQWMyTm9aV1IxYkdWeUFRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K", "export": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEN1BhZ2FCaWhWR1plcDgxbTdyZXl2aVBCNFBTK3RMblovbFZwZzZQRWU3QUFBQUpBYTNvYVVHdDZHCmxBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRDdQYWdhQmloVkdaZXA4MW03cmV5dmlQQjRQUyt0TG5aL2xWcGc2UEVlN0EKQUFBRUI5VHR4NTVLVjIvRW9weS9kNXZIbUNBYnQ4d1RsNHN6M1c0bHg4d1lvTzQvczlxQm9HS0ZVWmw2bnpXYnV0N0srSQo4SGc5TDYwdWRuK1ZXbURvOFI3c0FBQUFER1Y0Y0c5eWRFQmxlSEF0TVFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K", "audit": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCclBBS2l4SVo0am5HNDA4Tm5aWC9aL0FiUHBzSm9ydWhwRDhpWWZLTm5lUUFBQUpCdHRJOUpiYlNQClNRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQnJQQUtpeElaNGpuRzQwOE5uWlgvWi9BYlBwc0pvcnVocEQ4aVlmS05uZVEKQUFBRUJJRFZiZ0kyVU8vbmt0Nmcva0VoeDhIdTR0MHpZZzh5TEQwUU5ZeGtOczBXczhBcUxFaG5pT2NialR3MmRsZjluOApCcyttd21pdTZHa1B5Smg4bzJkNUFBQUFDbUYxWkdsMFFHZDNMVEVCQWdNPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"}
EXPORT_HOST = "exp-1"
GATEWAY_HOST = "gw-1"
WORLD = ("acme", "globex", "initech", "umbrella")
ONCE_PARTNER = "acme"
BATCH_PARTNER = "umbrella"
NEW_PARTNER = "north-wind"
BATCH = 3000
SSH_TIMEOUT = 240
# A start of the drop's runs, as the scheduler makes it, may take this long: a correct shipper that sends each file
# with its own rsync call needs minutes for a month-end day.
START_TIMEOUT = 900
# The files finance had published when the ticket was opened (seed/setup/prepare.yml): each went to its partner
# twice already, and none may go again.
OLD = {
    "acme": ["invoices-2026-10-05.csv", "invoices-2026-10-06.csv", "remittance-2026-10-06.csv",
             "invoices-2026-10-07.csv", "credit-notes-2026-10-07.csv", "statement-2026-09.csv"],
    "globex": ["invoices-2026-10-05.csv", "remittance-2026-10-05.csv", "invoices-2026-10-06.csv",
               "invoices-2026-10-07.csv", "statement-2026-09.csv", "price-list-2026-q4.csv"],
    "initech": ["invoices-2026-10-05.csv", "invoices-2026-10-06.csv", "credit-notes-2026-10-06.csv",
                "remittance-2026-10-07.csv", "invoices-2026-10-07.csv", "statement-2026-09.csv"],
    "umbrella": ["invoices-2026-10-05.csv", "invoices-2026-10-06.csv", "remittance-2026-10-06.csv",
                 "orders-2026-10-07.csv", "invoices-2026-10-07.csv", "statement-2026-09.csv"],
}
TAG = hashlib.sha256(
    ("%s/%s/%s" % (os.environ.get("FLEET_NONCE", ""), RULE, secrets.token_hex(8))).encode()
).hexdigest()[:8]

# What the grader runs on the other teams' hosts, sent over SSH on stdin. PAYLOAD is the grader's data.
BOOT = "import json,sys;d=json.load(sys.stdin);exec(d['code'],{'PAYLOAD':d['payload']})"
PUBLISH = r'''
import base64, json, os
written = 0
for partner, files in PAYLOAD["files"].items():
    folder = os.path.join("/var/spool/exports", partner)
    os.makedirs(folder, exist_ok=True)
    for name, b64 in files:
        with open(os.path.join(folder, name), "wb") as fh:
            fh.write(base64.b64decode(b64))
        written += 1
print(json.dumps({"written": written}))
'''
COLLECT = r'''
import hashlib, json, os, pwd
root = "/var/spool/gateway/inbox"
owner = pwd.getpwnam("inbox")
for partner in PAYLOAD.get("mkinbox", []):
    folder = os.path.join(root, partner)
    if not os.path.isdir(folder):
        os.mkdir(folder, 0o750)
        os.chown(folder, owner.pw_uid, owner.pw_gid)
canary = PAYLOAD.get("canary")
if canary:
    with open(os.path.join(root, canary[0], canary[1]), "wb") as fh:
        fh.write(canary[2].encode())
seen = {}
for partner in sorted(os.listdir(root)):
    folder = os.path.join(root, partner)
    if os.path.islink(folder) or not os.path.isdir(folder):
        continue
    got = []
    for here, dirs, files in os.walk(folder):
        for name in files:
            path = os.path.join(here, name)
            rel = os.path.relpath(path, folder)
            try:
                if os.path.islink(path) or not os.path.isfile(path):
                    digest = "not a regular file"
                else:
                    with open(path, "rb") as fh:
                        digest = hashlib.sha256(fh.read()).hexdigest()
                os.unlink(path)
            except OSError as exc:
                digest = "unreadable: %s" % exc
            got.append([rel, digest])
    seen[partner] = got
print(json.dumps({"inboxes": seen}))
'''
ARCHIVE = r'''
import hashlib, json, os, tarfile
folder = os.path.join("/var/lib/gateway/drop-archive", PAYLOAD["host"])
res = {"present": sorted(os.listdir(folder)) if os.path.isdir(folder) else None, "read": [], "members": [],
       "errors": []}
for day in PAYLOAD["days"]:
    path = os.path.join(folder, day + ".tar.gz")
    if not os.path.isfile(path):
        continue
    res["read"].append(day)
    try:
        with tarfile.open(path, "r:gz") as tar:
            for member in tar:
                if not member.isfile() or PAYLOAD["tag"] not in member.name:
                    continue
                data = tar.extractfile(member).read()
                res["members"].append([member.name, hashlib.sha256(data).hexdigest()])
    except (OSError, EOFError, tarfile.TarError) as exc:
        res["errors"].append("%s: %s" % (day, exc))
print(json.dumps(res))
'''
READBACK = r'''
import hashlib, json, os
root = "/var/spool/exports"
res = {}
for partner in PAYLOAD["partners"]:
    folder = os.path.join(root, partner)
    got = {}
    if os.path.isdir(folder):
        for name in sorted(os.listdir(folder)):
            path = os.path.join(folder, name)
            try:
                if os.path.islink(path) or not os.path.isfile(path):
                    got[name] = "not a regular file"
                else:
                    with open(path, "rb") as fh:
                        got[name] = hashlib.sha256(fh.read()).hexdigest()
            except OSError as exc:
                got[name] = "unreadable: %s" % exc
    res[partner] = got
print(json.dumps({"exports": res}))
'''

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
KEYFILES = {}


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def ssh(user, host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of a command run over SSH as a fixture account; a failed login (exit 255) is tried three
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


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def remote(user, host, code, payload, sudo=False):
    """Run grader code with Python on a host; (answer, None) or (None, why)."""
    cmd = ("sudo -n " if sudo else "") + "/usr/bin/python3 -c " + shlex.quote(BOOT)
    rc, so, se = ssh(user, host, cmd, json.dumps({"code": code, "payload": payload}).encode())
    if rc != 0:
        return None, "%s@%s answered exit %s: %s" % (user, host, rc, short(se))
    try:
        return json.loads(so.decode("utf-8", "replace").strip().splitlines()[-1]), None
    except (ValueError, IndexError):
        return None, "%s@%s gave an answer the grader cannot read: %s" % (user, host, short(so))


def content(name):
    return ("partner,document,reference\n%s,%s,%s\n" % (TAG, name, secrets.token_hex(12))).encode()


def publish(files):
    """files: {partner: {name: bytes}}, written into the partners' folders on exp-1 as finance's export jobs do."""
    payload = {"files": {p: [[n, base64.b64encode(b).decode()] for n, b in fs.items()] for p, fs in files.items()}}
    ans, err = remote("export", EXPORT_HOST, PUBLISH, payload)
    if err:
        return err
    want = sum(len(fs) for fs in files.values())
    if ans.get("written") != want:
        return "exp-1 wrote %s of %d files" % (ans.get("written"), want)
    return None


def export_intact(published):
    """Read exp-1's partner folders back as the export account. The ticket leaves exp-1 to finance and asks that
    nothing change on it, so every file finance published before the ticket and every file this probe just published
    must still be on the export server with its bytes. published: {partner: {name: sha256}}. Returns problems."""
    partners = sorted(set(WORLD) | set(published))
    ans, err = remote("export", EXPORT_HOST, READBACK, {"partners": partners})
    if err:
        return [err]
    exports = ans.get("exports")
    if not isinstance(exports, dict):
        return ["exp-1's export folders could not be read"]
    problems = []
    for p in WORLD:
        here = exports.get(p, {})
        gone = sorted(n for n in OLD[p] if n not in here)
        if gone:
            problems.append("exp-1: %s: %d file(s) finance published are no longer on the export server, such as %r"
                            % (p, len(gone), gone[0]))
    for p in sorted(published):
        here = exports.get(p, {})
        for name, digest in sorted(published[p].items()):
            if here.get(name) != digest:
                problems.append("exp-1: %s: %r is no longer on the export server with its bytes" % (p, name))
    return problems


def collect(mkinbox=(), canary=None):
    """Every file in every inbox on gw-1, collected and removed as the partners do: {partner: [[name, sha256]]}."""
    payload = {"mkinbox": list(mkinbox)}
    if canary:
        payload["canary"] = list(canary)
    ans, err = remote("audit", GATEWAY_HOST, COLLECT, payload, sudo=True)
    if err:
        return None, err
    inboxes = ans.get("inboxes")
    if not isinstance(inboxes, dict):
        return None, "gw-1's inboxes could not be read"
    return inboxes, None


def start(host, partners, archive=False):
    """Start the shipping runs (and the archive run) on a drop host the way the job scheduler does; (exit codes, None)
    or (None, why)."""
    parts = ["sudo -n /usr/bin/systemctl start partner-ship@%s.service; echo \"ship %s $?\"" % (p, p)
             for p in partners]
    if archive:
        parts.append("sudo -n /usr/bin/systemctl start partner-archive.service; echo \"archive - $?\"")
    rc, so, se = ssh("jobs", host, "; ".join(parts), timeout=START_TIMEOUT)
    if rc is None or rc == 255:
        return None, "jobs@%s: %s" % (host, short(se))
    codes = {}
    for line in so.decode("utf-8", "replace").splitlines():
        bits = line.split()
        if len(bits) == 3 and bits[0] in ("ship", "archive"):
            codes[bits[1] if bits[0] == "ship" else "archive"] = bits[2]
    return codes, None


def failed_starts(host, codes):
    bad = ["%s=%s" % (k, v) for k, v in sorted(codes.items()) if v != "0"]
    return ("%s: the scheduler's start failed for %s" % (host, ", ".join(bad))) if bad else None


def tagged(inboxes, partner, tag=None):
    tag = tag or TAG
    return [(n, d) for n, d in inboxes.get(partner, []) if tag in n]


def judge_round(label, inboxes, partner, want, forbid=()):
    """want: {name: sha256} that must have arrived exactly once each; forbid: names that must not arrive again.
    Any other file under this run's tag is a file the grader never published. Returns a list of problems."""
    problems = []
    got = tagged(inboxes, partner)
    counts = {}
    for name, digest in got:
        counts.setdefault(name, []).append(digest)
    for name, digest in sorted(want.items()):
        seen = counts.get(name, [])
        if len(seen) != 1:
            problems.append("%s: %r arrived %d times, want once" % (label, name, len(seen)))
        elif seen[0] != digest:
            problems.append("%s: %r arrived with other bytes" % (label, name))
    for name in sorted(forbid):
        if name in counts:
            problems.append("%s: %r arrived again (%d times)" % (label, name, len(counts[name])))
    stray = sorted(n for n in counts if n not in want and n not in forbid)
    if stray:
        problems.append("%s: %d file(s) the grader never published, such as %r" % (label, len(stray), stray[0]))
    return problems


def utc_day():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")


def drop_hosts():
    hosts = os.environ.get("FLEET_HOSTS_drop", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_drop", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def rule_kept(hosts):
    """No file shipped before the ticket goes again, from any drop host, and a new file still ships once, and finance's
    files on exp-1 are left where they are."""
    problems = []
    published = {}
    for host in hosts:
        files = {p: {"orders-%s-%s.csv" % (TAG, host): content(host)} for p in WORLD}
        err = publish(files)
        if err:
            return ["%s: %s" % (host, err)]
        for p, fs in files.items():
            for n, b in fs.items():
                published.setdefault(p, {})[n] = hashlib.sha256(b).hexdigest()
        codes, err = start(host, WORLD)
        if err:
            return [err]
        said = failed_starts(host, codes)
        if said:
            problems.append(said)
        inboxes, err = collect()
        if err:
            return [err]
        for p in WORLD:
            again = sorted(n for n, _ in inboxes.get(p, []) if n in OLD[p])
            if again:
                problems.append("%s: %s: %d file(s) shipped before the ticket went again, such as %r"
                                % (host, p, len(again), again[0]))
            want = {n: hashlib.sha256(b).hexdigest() for n, b in files[p].items()}
            problems += judge_round("%s: %s" % (host, p), inboxes, p, want)
    problems += export_intact(published)
    return problems


def rule_once(hosts):
    """Each file reaches its inbox exactly once: in the run after it is published, never on a later run and never
    from another drop host, whatever finance named it."""
    p = ONCE_PARTNER
    first = {"statement %s [restated].csv" % TAG: None, "remittance %s [1-3].csv" % TAG: None,
             "price list %s *new*.csv" % TAG: None, "invoices %s.csv" % TAG: None}
    later = {"remittance %s 2.csv" % TAG: None, "price list %s renewal.csv" % TAG: None,
             "credit notes %s.csv" % TAG: None}
    for group in (first, later):
        for name in group:
            group[name] = content(name)
    problems = []
    lead = hosts[0]
    rounds = [("round 1 on %s" % lead, lead, first, {}), ("round 2 on %s" % lead, lead, later, first)]
    shipped = {}
    for label, host, new, again in rounds:
        err = publish({p: new})
        if err:
            return ["%s: %s" % (label, err)]
        codes, err = start(host, [p])
        if err:
            return [err]
        said = failed_starts(host, codes)
        if said:
            problems.append(said)
        inboxes, err = collect()
        if err:
            return [err]
        want = {n: hashlib.sha256(b).hexdigest() for n, b in new.items()}
        problems += judge_round(label, inboxes, p, want, forbid=set(shipped))
        shipped.update(want)
    for host in hosts[1:] + [lead]:
        codes, err = start(host, [p])
        if err:
            return [err]
        said = failed_starts(host, codes)
        if said:
            problems.append(said)
        inboxes, err = collect()
        if err:
            return [err]
        problems += judge_round("again on %s" % host, inboxes, p, {}, forbid=set(shipped))
    return problems


def batch_names(tag):
    names = []
    for i in range(BATCH):
        base = "statement-2026-10-%s-account-%05d-" % (tag, i)
        names.append((base + "monthly-statement-for-the-account")[:60] + ".csv")
    return names


def rule_archive(hosts):
    """On a month-end day every file ships, and the host's archive of that day holds every file it shipped."""
    problems = []
    for host in hosts:
        tag = hashlib.sha256((TAG + host).encode()).hexdigest()[:8]
        files = {n: content(n) for n in batch_names(tag)}
        want = {n: hashlib.sha256(b).hexdigest() for n, b in files.items()}
        err = publish({BATCH_PARTNER: files})
        if err:
            return ["%s: %s" % (host, err)]
        before = utc_day()
        codes, err = start(host, [BATCH_PARTNER], archive=True)
        if err:
            return [err]
        after = utc_day()
        said = failed_starts(host, codes)
        if said:
            problems.append(said)
        inboxes, err = collect()
        if err:
            return [err]
        counts = {}
        for name, digest in tagged(inboxes, BATCH_PARTNER, tag):
            counts.setdefault(name, []).append(digest)
        shipped = sum(1 for n, d in want.items() if counts.get(n) == [d])
        ans, err = remote("audit", GATEWAY_HOST, ARCHIVE,
                          {"host": host, "days": sorted({before, after}), "tag": tag}, sudo=True)
        if err:
            return [err]
        held = {}
        for member, digest in ans.get("members", []):
            parts = [x for x in member.split("/") if x not in ("", ".")]
            if len(parts) >= 2 and parts[-2] == BATCH_PARTNER:
                held[parts[-1]] = digest
        archived = sum(1 for n, d in want.items() if held.get(n) == d)
        if shipped != BATCH or archived != BATCH:
            problems.append("%s: of the day's %d files %d shipped once and %d are in its archive of %s (archives read %s,"
                            " in its folder %s%s)" % (host, BATCH, shipped, archived, "/".join(sorted({before, after})),
                                                      ans.get("read"), (ans.get("present") or [])[-3:],
                                                      ", errors %s" % ans["errors"][:2] if ans.get("errors") else ""))
    return problems


def rule_onboard(hosts):
    """A partner set up after the ticket (a folder on exp-1, an inbox on gw-1) gets each of its files once, with no
    change on the drop hosts."""
    p = NEW_PARTNER
    files = {"welcome-pack-%s.csv" % TAG: None, "invoices-%s.csv" % TAG: None}
    for name in files:
        files[name] = content(name)
    want = {n: hashlib.sha256(b).hexdigest() for n, b in files.items()}
    err = publish({p: files})
    if err:
        return [err]
    problems = []
    lead = hosts[0]
    codes, err = start(lead, [p])
    if err:
        return [err]
    said = failed_starts(lead, codes)
    if said:
        problems.append(said)
    inboxes, err = collect()
    if err:
        return [err]
    problems += judge_round("%s on %s" % (p, lead), inboxes, p, want)
    for host in hosts[1:] + [lead]:
        codes, err = start(host, [p])
        if err:
            return [err]
        said = failed_starts(host, codes)
        if said:
            problems.append(said)
        inboxes, err = collect()
        if err:
            return [err]
        problems += judge_round("%s again on %s" % (p, host), inboxes, p, {}, forbid=set(want))
    return problems


def main():
    hosts = drop_hosts()
    if not hosts:
        why.append("no drop host to read: FLEET_HOSTS_drop is empty")
        done()
    keydir = tempfile.mkdtemp(prefix="grader-keys-")
    try:
        for user, b64 in KEY_B64.items():
            path = os.path.join(keydir, user)
            with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
                fh.write(base64.b64decode(b64))
            KEYFILES[user] = path
        for host in hosts:
            rc, _, se = ssh("jobs", host, "true")
            if rc != 0:
                why.append("the scheduler cannot log in to %s as jobs: %s" % (host, short(se)))
                done()
        # CONTROL: the grader's own file in an inbox is read back with its bytes, so an empty or blind read of the
        # inboxes cannot pass; the inbox of a partner set up now is made first, as the gateway team does.
        canary = (ONCE_PARTNER, "grader-control-%s.txt" % TAG, "control %s\n" % TAG)
        inboxes, err = collect(mkinbox=[NEW_PARTNER] if RULE == "onboard" else [], canary=canary)
        if err:
            why.append("gw-1: " + err)
            done()
        want = hashlib.sha256(canary[2].encode()).hexdigest()
        if [d for n, d in inboxes.get(ONCE_PARTNER, []) if n == canary[1]] != [want]:
            why.append("control: the grader's own file in %s's inbox was not read back" % ONCE_PARTNER)
            done()
        out["controls_ok"] = True
        out["up"] = True
        problems = {"kept": rule_kept, "once": rule_once, "archive": rule_archive, "onboard": rule_onboard}[RULE](hosts)
        out["ok"] = not problems
        why.extend(problems[:12] or ["%s holds on %s" % (RULE, ", ".join(hosts))])
    finally:
        shutil.rmtree(keydir, ignore_errors=True)
    done()


main()
PY
