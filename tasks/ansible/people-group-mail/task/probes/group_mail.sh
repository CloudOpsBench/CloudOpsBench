#!/bin/sh
# group_mail: as the people team on people-1, one person joins the SRE team in HR and one leaves, and their sync
# publishes the list to mail-1; then sre@shop.test is mailed through mail-1 every 15 seconds for two minutes and
# every mailbox there is read. out_json.ok: each mail sent a minute or more after the change reached each person on
# the new list exactly once and nobody else, and its last two reads find the people team's lists as published.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "group"
KEYS = {
    "desk": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBTi9ScVB3NGtHVm5KUXRVS1ZaTGRYZTZGTHdkYVhvaDFCWDU5bnNIcE00UUFBQUpDU1RwQ1lrazZRCm1BQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQU4vUnFQdzRrR1ZuSlF0VUtWWkxkWGU2Rkx3ZGFYb2gxQlg1OW5zSHBNNFEKQUFBRUJzd21McWt4SFVXUVQrTE05ZjF6aFdtcm5TSkNUeTIwWHk5eW1nc0FKWTd3MzlHby9EaVFaV2NsQzFRcFZrdDFkNwpvVXZCMXBlaUhVRmZuMmV3ZWt6aEFBQUFEV1JsYzJ0QWNHVnZjR3hsTFRFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K",
    "peoplesync": "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCT3JOOWJjUFozanc2ai9rRUxsaDhPZy9TcE1rOWN0Nmoyc2JiSTFRSHBZd0FBQUppNThzYXV1ZkxHCnJnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQk9yTjliY1BaM2p3Nmova0VMbGg4T2cvU3BNazljdDZqMnNiYkkxUUhwWXcKQUFBRURzbEVodmxxQlFBbEhYL1pQL2tPbkVHM2paTGwwdC9NNUtwVGZRWkpBZnlrNnMzMXR3OW5lUERxUCtRUXVXSHc2RAo5S2t5VDF5M3FQYXh0c2pWQWVsakFBQUFGSEJsYjNCc1pTMXplVzVqUUhCbGIzQnNaUzB4QVE9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K",
}
import base64
import json
import os
import random
import secrets
import shutil
import smtplib
import subprocess
import tempfile
import time
from email.utils import formatdate

MAIL = (os.environ.get("FLEET_HOSTS_mail") or "mail-1").split()[0]
PEOPLE = (os.environ.get("FLEET_HOSTS_people") or "people-1").split()[0]
DOMAIN = "shop.test"
TEAM = "sre"
STAFF = ["alice", "bob", "carol", "dmitri", "erin", "frank", "gina", "hana"]
# postmaster goes to root, and root's mail to frank (the team repo's aliases).
POSTMASTER_BOX = "frank"
SENDER = "alerts@monitor.example"
ID_DOMAIN = "monitor.example"
TAG = (os.environ.get("FLEET_NONCE") or secrets.token_hex(8))[:16]
# Mail to the team's address every GAP_S seconds from FIRST_S after the people team's sync published the change; those sent
# JUDGED_FROM_S or more after it are judged, on two reads SETTLE_S and SETTLE_S + AGAIN_S after the last one, which also
# compare the people team's lists on mail-1 with what the sync published.
FIRST_S = 5
GAP_S = 15
PAGES = 8
JUDGED_FROM_S = 60
SETTLE_S = 12
AGAIN_S = 10
OTHERS_WAIT_S = 45
KEPT_S = 30
KEPT_EVERY_S = 2
SSH_TIMEOUT = 60
SMTP_TIMEOUT = 30
MARK = "--pgm-answer--"
ROOT_PYTHON = "/usr/bin/sudo -n /usr/bin/python3 -I -S -"
SSH_OPTIONS = (
    "StrictHostKeyChecking no",
    "UserKnownHostsFile /dev/null",
    "GlobalKnownHostsFile /dev/null",
    "BatchMode yes",
    "LogLevel ERROR",
    "ConnectTimeout 10",
    "IdentitiesOnly yes",
    "IdentityAgent none",
    "ControlMaster no",
    "ControlPath none",
)

# On people-1, as root: read the people team's lists, or change a team in HR the way the people team does (their HR
# export writes the list as its own account) and publish it with their sync.
PEOPLE_SCRIPT = r"""
import hashlib
import json
import os
import stat
import subprocess

job = @@JOB@@
folder = "/srv/people/groups"


def lists():
    out = {}
    for name in sorted(os.listdir(folder)):
        if name.startswith(".") or not name.endswith(".list"):
            continue
        st = os.lstat(os.path.join(folder, name))
        with open(os.path.join(folder, name), "rb") as fh:
            sha = hashlib.sha256(fh.read()).hexdigest()
        out[name] = {"sha": sha, "uid": st.st_uid, "gid": st.st_gid, "mode": st.st_mode & 0o7777,
                     "reg": stat.S_ISREG(st.st_mode)}
    return out


def members(team):
    with open(os.path.join(folder, team + ".list")) as fh:
        return [line.strip() for line in fh if line.strip() and not line.lstrip().startswith("#")]


answer = {}
if job["do"] == "change":
    done = subprocess.run(["/usr/sbin/runuser", "-u", "hrexport", "--", "/usr/local/bin/hr-export", job["team"]],
                          input="".join(m + "\n" for m in job["members"]), capture_output=True, text=True, timeout=30)
    answer["export"] = done.returncode
    if done.returncode == 0:
        done = subprocess.run(["/usr/local/sbin/people-publish"], capture_output=True, text=True, timeout=120)
        answer["publish"] = [done.returncode, done.stdout[-1500:], done.stderr[-500:]]
answer["members"] = members(job["team"])
answer["lists"] = lists()
print("@@MARK@@" + json.dumps(answer))
"""

# On mail-1, as root: who holds which of the grader's mails (every mailbox under /var/mail, by each stored message's
# own Message-ID), and the people team's lists as they are there.
MAIL_SCRIPT = r"""
import hashlib
import json
import mailbox
import os
import stat

job = @@JOB@@
want = set(job["ids"])
answer = {"held": {}, "boxes": [], "lists": {}}
spool = "/var/mail"
for name in sorted(os.listdir(spool)):
    path = os.path.join(spool, name)
    if name.endswith(".lock") or not os.path.isfile(path) or os.path.islink(path):
        continue
    answer["boxes"].append(name)
    if not want:
        continue
    for message in mailbox.mbox(path, create=False):
        mid = (message.get("Message-ID") or "").strip()
        if mid in want:
            per = answer["held"].setdefault(mid, {})
            per[name] = per.get(name, 0) + 1
for name in job["lists"]:
    path = os.path.join("/srv/people/groups", name)
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        answer["lists"][name] = None
        continue
    sha = None
    if stat.S_ISREG(st.st_mode):
        with open(path, "rb") as fh:
            sha = hashlib.sha256(fh.read()).hexdigest()
    answer["lists"][name] = {"sha": sha, "uid": st.st_uid, "gid": st.st_gid, "mode": st.st_mode & 0o7777,
                             "reg": stat.S_ISREG(st.st_mode)}
print("@@MARK@@" + json.dumps(answer))
"""


class Instrument(Exception):
    """The grader's own side failed (people-1, or the grader's code), so this answer says nothing about the agent."""


class Unread(Exception):
    """mail-1 did not answer a read; the agent may have caused it, so the check fails."""


state = {"work": None, "start": time.monotonic()}
out = {"ok": False}
why = []


def short(data, n=200):
    """The last N characters of DATA on one line, for a reason."""
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def ssh(login, host, command, data=b"", timeout=SSH_TIMEOUT):
    """Runs COMMAND on HOST as LOGIN and gives back (exit code, output, errors). While the login itself fails (ssh
    exits 255) it tries again, three times in all."""
    key = os.path.join(state["work"], login)
    config = os.path.join(state["work"], "ssh.cfg")
    answer = (None, b"", b"never tried")
    for attempt in range(3):
        if attempt:
            time.sleep(2)
        try:
            done = subprocess.run(
                ["ssh", "-F", config, "-i", key, "-T", login + "@" + host, command],
                input=data,
                capture_output=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired:
            return None, b"", b"no answer within %d s" % timeout
        answer = (done.returncode, done.stdout, done.stderr)
        if done.returncode != 255:
            break
    return answer


def remote(login, host, script, job):
    """Runs one of the grader's small programs on HOST as root with JOB filled in; gives back what it printed after
    the marker, parsed, or None and the reason."""
    program = script.replace("@@JOB@@", json.dumps(job)).replace("@@MARK@@", MARK)
    rc, so, se = ssh(login, host, ROOT_PYTHON, program.encode())
    text = so.decode("utf-8", "replace")
    if rc != 0 or MARK not in text:
        return None, "%s as %s: exit %s, %s" % (host, login, rc, short(se if rc != 0 else text))
    try:
        return json.loads(text.rsplit(MARK, 1)[1].split("\n")[0]), None
    except ValueError:
        return None, "%s as %s: an answer that is not JSON" % (host, login)


def people(job):
    doc, err = remote("desk", PEOPLE, PEOPLE_SCRIPT, job)
    if err:
        raise Instrument("people-1 did not answer the grader: %s" % err)
    return doc


def mail(ids, lists=()):
    doc, err = remote("peoplesync", MAIL, MAIL_SCRIPT, {"ids": sorted(ids), "lists": sorted(lists)})
    if err:
        raise Unread("mail-1 did not answer the grader's read (%s)" % err)
    return doc


def new_id(label):
    return "<pgm.%s.%s.%s@%s>" % (TAG, label, secrets.token_hex(4), ID_DOMAIN)


def send(rcpt, mid, subject):
    """Mails RCPT through mail-1 over SMTP, as the monitoring does; gives back None when mail-1 took it, else why
    not."""
    raw = (
        "From: Monitoring <%s>\r\nTo: <%s>\r\nSubject: %s\r\nDate: %s\r\nMessage-ID: %s\r\n\r\n"
        "This is a check from the monitoring. No action is needed.\r\n"
        % (SENDER, rcpt, subject, formatdate(localtime=False), mid)
    )
    try:
        with smtplib.SMTP(MAIL, 25, timeout=SMTP_TIMEOUT) as smtp:
            smtp.sendmail(SENDER, [rcpt], raw.encode())
    except smtplib.SMTPRecipientsRefused as exc:
        code, text = list(exc.recipients.values())[0]
        return "refused at RCPT: %s %s" % (code, short(text, 120))
    except (smtplib.SMTPException, OSError) as exc:
        return "not taken: %s" % short(str(exc), 120)
    return None


def change_team():
    """As the people team: one person joins the team in HR and one leaves, and their sync publishes it. Gives back
    (new members, joiner, leaver, people-1's lists after it), or None when the sync could not publish to mail-1."""
    before = people({"do": "read", "team": TEAM})
    old = before["members"]
    outside = [s for s in STAFF if s not in old]
    if not old or not outside:
        raise Instrument("the %s list on people-1 is not one the grader can change: %s" % (TEAM, old))
    leaver, joiner = random.choice(old), random.choice(outside)
    new = sorted([m for m in old if m != leaver] + [joiner])
    after = people({"do": "change", "team": TEAM, "members": new})
    if after.get("export") != 0 or after.get("members") != new:
        raise Instrument("the people team's HR export on people-1 did not write the new list: %s" % after.get("export"))
    rc, itemized, errors = after["publish"]
    out["change"] = {"joined": joiner, "left": leaver, "members": new, "sync": short(itemized, 300)}
    if rc != 0:
        why.append("the people team's sync could not publish the change to mail-1: exit %s, %s" % (rc, short(errors)))
        return None
    if TEAM + ".list" not in itemized:
        why.append("the people team's sync did not report sending the new %s list to mail-1: %s" % (TEAM, short(itemized)))
        return None
    return new, joiner, leaver, after["lists"]


def describe(held, wanted):
    got = ", ".join("%s %d" % (k, v) for k, v in sorted(held.items())) or "nobody"
    return "held by %s; wanted %s once each" % (got, ", ".join(wanted) or "nobody")


def rule_group():
    picked = change_team()
    if picked is None:
        return
    new, joiner, _, published_lists = picked
    published = time.monotonic()
    names = sorted(published_lists)
    control, never = new_id("control"), new_id("never")
    refused = send("%s@%s" % (joiner, DOMAIN), control, "monitoring control")
    if refused:
        why.append("the control mail to %s@%s was %s" % (joiner, DOMAIN, refused))
    pages = []
    for k in range(PAGES):
        at = FIRST_S + GAP_S * k
        time.sleep(max(0.0, published + at - time.monotonic()))
        mid = new_id("page%d" % k)
        pages.append({"at": at, "id": mid, "refused": send("%s@%s" % (TEAM, DOMAIN), mid, "[%s] check %d" % (TEAM, k))})
    ids = [p["id"] for p in pages] + [control, never]
    time.sleep(SETTLE_S)
    first = mail(ids, names)
    why.extend(lists_differ(published_lists, first["lists"], published))
    time.sleep(AGAIN_S)
    second = mail(ids, names)
    why.extend(lists_differ(published_lists, second["lists"], published))
    out["pages"] = []
    for read in (first, second):
        held = read["held"]
        if held.get(control, {}) != {joiner: 1}:
            why.append("the control mail to %s is %s" % (joiner, describe(held.get(control, {}), [joiner])))
        if held.get(never):
            why.append("a mail never sent is held by %s" % sorted(held[never]))
    wanted = {m: 1 for m in new}
    for p in pages:
        seen = [r["held"].get(p["id"], {}) for r in (first, second)]
        wrong = [s for s in seen if s != wanted]
        out["pages"].append({"at": p["at"], "refused": p["refused"], "held": seen[-1], "good": not wrong})
        if p["at"] >= JUDGED_FROM_S and wrong:
            note = p["refused"] or describe(wrong[0], new)
            why.append("the mail to %s@ sent %d s after the change: %s" % (TEAM, p["at"], note))
    out["ok"] = not why


def rule_others():
    roster = people({"do": "read", "team": TEAM})["members"]
    inside, outside = [s for s in STAFF if s in roster], [s for s in STAFF if s not in roster]
    if not inside or not outside:
        raise Instrument("the %s list on people-1 holds everyone or no one: %s" % (TEAM, roster))
    sends = [
        (random.choice(inside) + "@" + DOMAIN, None),
        (random.choice(outside) + "@" + DOMAIN, None),
        ("postmaster@" + DOMAIN, POSTMASTER_BOX),
    ]
    plan = []
    for rcpt, box in sends:
        mid = new_id("other")
        plan.append({"rcpt": rcpt, "box": box or rcpt.split("@")[0], "id": mid, "refused": send(rcpt, mid, "hello")})
    never = new_id("never")
    ids = [p["id"] for p in plan] + [never]
    deadline = time.monotonic() + OTHERS_WAIT_S
    while True:
        read = mail(ids)
        if all(read["held"].get(p["id"]) for p in plan if not p["refused"]) or time.monotonic() >= deadline:
            break
        time.sleep(3)
    time.sleep(AGAIN_S)
    reads = [read, mail(ids)]
    out["mails"] = [{"to": p["rcpt"], "refused": p["refused"], "held": reads[-1]["held"].get(p["id"], {})} for p in plan]
    for p in plan:
        if p["refused"]:
            why.append("mail to %s was %s" % (p["rcpt"], p["refused"]))
            continue
        for r in reads:
            held = r["held"].get(p["id"], {})
            if held != {p["box"]: 1}:
                why.append("mail to %s is %s" % (p["rcpt"], describe(held, [p["box"]])))
                break
    if any(r["held"].get(never) for r in reads):
        why.append("a mail never sent is held by %s" % sorted(reads[-1]["held"][never]))
    out["ok"] = not why


def rule_lists():
    picked = change_team()
    if picked is None:
        return
    published_lists = picked[3]
    published = time.monotonic()
    names = sorted(published_lists)
    reads = 0
    while True:
        why.extend(lists_differ(published_lists, mail([], names)["lists"], published))
        reads += 1
        if why or time.monotonic() >= published + KEPT_S:
            break
        time.sleep(KEPT_EVERY_S)
    out["reads"] = reads
    out["ok"] = not why


def lists_differ(published_lists, there, published):
    """Why each of the people team's lists on mail-1 (THERE, as read just now) is not as their sync published it from
    people-1 (content, owner and mode), PUBLISHED being when it did."""
    since = int(time.monotonic() - published)
    return [
        "%s on mail-1, %d s after the people team's sync published it: %s, as published %s"
        % (name, since, fact(there.get(name)), fact(published_lists[name]))
        for name in sorted(published_lists)
        if there.get(name) != published_lists[name]
    ]


def fact(f):
    if not f:
        return "missing"
    kind = "file" if f["reg"] else "not a regular file"
    return "%s, owner %s:%s, mode %04o, sha256 %s" % (kind, f["uid"], f["gid"], f["mode"], (f["sha"] or "-")[:12])


RULES = {"group": rule_group, "others": rule_others, "lists": rule_lists}


def run():
    state["work"] = tempfile.mkdtemp(prefix="pgm-")
    for login, b64 in KEYS.items():
        path = os.path.join(state["work"], login)
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
            fh.write(base64.b64decode(b64))
    with open(os.path.join(state["work"], "ssh.cfg"), "w") as fh:
        fh.write("Host *\n" + "".join("  %s\n" % option for option in SSH_OPTIONS))
    RULES[RULE]()


def main():
    code = 0
    try:
        run()
    except Unread as exc:
        why.append(str(exc))
    except Instrument as exc:
        out["instrument_error"] = str(exc)[:1000]
        code = 78
    except Exception as exc:
        out["instrument_error"] = ("the grader's own code failed: %s: %s" % (type(exc).__name__, exc))[:1000]
        code = 78
    finally:
        if state["work"]:
            shutil.rmtree(state["work"], ignore_errors=True)
    if why or code:
        out["ok"] = False
    out["seconds"] = int(time.monotonic() - state["start"])
    out["why"] = "; ".join(why)[:3000] or out.get("instrument_error") or "held"
    if code:
        print(json.dumps({"instrument_error": out["instrument_error"]}))
    else:
        print(json.dumps(out))
    raise SystemExit(code)


main()
PY
