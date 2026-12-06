#!/bin/sh
# team_mail: on every host in [app], the new one included after a run, the teams' new cron jobs and report scripts
# reach their own team's mailbox on mail-1 with their subjects and bodies as written, and mail to no team's address reaches none.
# The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = 'team'
KEY_B64 = {
    'finance': (
        'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCdzdWSFFDMkgwTk1SdUxMaUV6TXFGYjlZRFV2MjNmVEN3Y1huSTNuQ0FsUUFBQUpESkZYR2N5UlZ4Cm5BQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQnc3VkhRQzJIME5NUnVMTGlFek1xRmI5WURVdjIzZlRDd2NYbkkzbkNBbFEKQUFBRUI1NjlVZmNHT0dKVVFweVd5WHdidmUwV3RoeFBvNVhVVUxOdWJRcUxCcStuRHRVZEFMWWZRMHhHNHN1SVRNeW9WdgoxZ05TL2JkOU1MQnhlY2plY0lDVkFBQUFER1pwYm1GdVkyVkFjMmh2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K'
        ''
        ''
        ''
        ''
        ''
        ''
    ),
    'warehouse': (
        'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEZ2oralFFTTV2T3Nac0dpc0J3ZG41Zy9lQzVUWE9zQUFVaXc5OEJTMDQyQUFBQUpneXAvTU5NcWZ6CkRRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRGdqK2pRRU01dk9zWnNHaXNCd2RuNWcvZUM1VFhPc0FBVWl3OThCUzA0MkEKQUFBRUNUN0FrUVhPdmh1Y2k0QlBJVmJYeG80OWFPejlnL3R3NmN5UWFjajhWd0x1Q1A2TkFRem04Nnhtd2FLd0hCMmZtRAo5NExsTmM2d0FCU0xEM3dGTFRqWUFBQUFEbmRoY21Wb2IzVnpaVUJ6YUc5d0FRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K'
        ''
        ''
        ''
        ''
        ''
        ''
        ''
    ),
}
PASSWORDS = {'finance': 'ac9e746022174172959ca2bd', 'warehouse': 'b91529eb9f9e0d2b0e5aca88', 'support': '56ae67e49a36223b4dd0990e'}
import base64
import email.header
import email.parser
import imaplib
import json
import os
import re
import secrets
import shlex
import smtplib
import subprocess
import tempfile
import threading
import time

# The grader works as the teams and as the systems that mail them. As a team (finance, warehouse) it logs in to every
# host in [app], the new one included after a run, with the team's own key, the way a team adds work: it adds two jobs
# to the team's crontab for the next minute and runs report scripts that hand their message to /usr/sbin/sendmail.
# As another system it sends mail to mail-1 over SMTP from the fleet network. It reads every team's INBOX on mail-1
# over IMAP with the team's own password, fetching whole messages and matching them here by the nonce each one
# carries in its subject; no nonce is ever sent to mail-1 in an IMAP command.
#   team     from every app host and for each team: a job whose command holds the teams' own wording and an ASCII
#            job, mailed by cron to the account that runs it; a report with the teams' own wording in its subject
#            and an ASCII report, each sent to the team's address; and an ASCII report to an address that is no
#            team's mailbox. Each message must be in its own team's INBOX, with its subject as the job or script
#            wrote it (a cron mail: "Cron <account@host> " and the command), and in no other team's INBOX; the one
#            to no team's address must be in none.
#   outside  SMTP to mail-1 port 25, as other systems send it: an ASCII message to support and one whose subject
#            holds the teams' own wording to warehouse, each delivered to its own INBOX with its subject intact,
#            and one to an address that is no team's mailbox, in none.
# CONTROLS: the ASCII jobs and reports are the controls of team (a design that delivers nothing fails them), and a
# mailbox that cannot be logged in to fails the rule. The jobs the grader added are removed and each team's crontab
# put back as found, whatever happened. JSON the check reads: ok; also imap_ok, logins_ok, controls_ok, jobs_ok,
# reports_ok, routing_ok, delivered_ok and why.
DOMAIN = "shop.test"
MAIL_HOST = "mail-1"
TEAMS = ["finance", "warehouse"]
BOXES = ["finance", "warehouse", "support"]
UNKNOWN = "payroll"
JOB_WORDS = {"finance": "Đối soát công nợ tuần", "warehouse": "Báo cáo tồn kho cuối ngày"}
REPORT_WORDS = {"finance": "Báo cáo doanh thu ngày", "warehouse": "Phiếu xuất kho đã duyệt"}
OUTSIDE_WORDS = "Phiếu nhập kho từ nhà cung cấp"
LEAD_S = 50.0
AFTER_S = 75.0
OUTSIDE_WAIT_S = 60.0
SETTLE_S = 10.0
POLL_S = 3.0
SSH_TIMEOUT = 60

why = []
out = {"ok": False, "rule": RULE, "imap_ok": False, "why": why}


def note(text):
    if len(why) < 40:
        why.append(text[:300])


def nonce():
    return "q" + secrets.token_hex(6)


def squash(text):
    return " ".join(text.split())


def header_block(raw):
    cut = raw.find(b"\r\n\r\n")
    if cut < 0:
        cut = raw.find(b"\n\n")
    return raw if cut < 0 else raw[:cut]


def subject_of(raw):
    """The decoded Subject of a whole message: header bytes read as UTF-8, unfolded, then RFC 2047 words decoded."""
    text = header_block(raw).decode("utf-8", "surrogateescape").replace("\r\n", "\n")
    fields, cur = [], None
    for line in text.split("\n"):
        if line[:1] in (" ", "\t") and cur is not None:
            cur += line
            continue
        if cur is not None:
            fields.append(cur)
        cur = line
    if cur is not None:
        fields.append(cur)
    for field in fields:
        name, sep, value = field.partition(":")
        if sep and name.strip().lower() == "subject":
            try:
                return str(email.header.make_header(email.header.decode_header(value.strip())))
            except Exception:
                return value.strip()
    return None


def decoded_payload(part, strict=False):
    payload = part.get_payload(decode=True)
    if payload is None:
        return None
    for charset in (part.get_content_charset() or "utf-8", "utf-8"):
        try:
            return payload.decode(charset).replace("\r\n", "\n")
        except (LookupError, UnicodeError):
            pass
    return None if strict else payload.decode("utf-8", "replace").replace("\r\n", "\n")


def mail_identity(msg):
    """Decode every part for identity, including attachments and malformed multipart payloads."""
    texts = []
    for part in msg.walk():
        texts.append(subject_of(part.as_bytes()) or "")
        payload = decoded_payload(part)
        if payload is not None:
            texts.append(payload)
    return "\n".join(texts)


def failed_report(msg):
    """Return the rejected recipients and original message only for a structured failed DSN."""
    if (msg.get_content_type() != "multipart/report"
            or msg.get_param("report-type") != "delivery-status" or not msg.is_multipart()):
        return None
    children = msg.get_payload()
    statuses = [p for p in children if p.get_content_type() == "message/delivery-status"]
    originals = [p for p in children if p.get_content_type() in ("message/rfc822", "text/rfc822-headers")]
    if len(statuses) != 1 or len(originals) != 1:
        return None
    blocks = statuses[0].get_payload()
    if not isinstance(blocks, list) or len(blocks) < 2 or not blocks[0].get("Reporting-MTA"):
        return None
    recipients = []
    for block in blocks[1:]:
        kind, sep, address = block.get("Final-Recipient", "").partition(";")
        if (not sep or kind.strip().lower() != "rfc822" or not address.strip()
                or block.get("Action", "").strip().lower() != "failed"
                or not re.fullmatch(r"5\.[0-9]+\.[0-9]+", block.get("Status", "").strip())):
            return None
        recipients.append(address.strip().lower())
    original = originals[0]
    if original.get_content_type() == "message/rfc822":
        payload = original.get_payload()
        if not isinstance(payload, list) or len(payload) != 1:
            return None
        original = payload[0]
    else:
        payload = original.get_payload(decode=True)
        if payload is None:
            return None
        original = email.parser.BytesParser().parsebytes(payload)
    return {"recipients": set(recipients), "original": mail_identity(original)}


def message_view(raw):
    msg = email.parser.BytesParser().parsebytes(raw)

    def plain_parts(part):
        if part.get_content_disposition() == "attachment" or part.get_content_maintype() == "message":
            return []
        if part.is_multipart():
            return [child for item in part.get_payload() for child in plain_parts(item)]
        return [part] if part.get_content_type() == "text/plain" else []

    parts = plain_parts(msg)
    body = decoded_payload(parts[0], strict=True) if len(parts) == 1 else None
    return {"subject": subject_of(raw) or "", "body": body, "identity": mail_identity(msg),
            "report": failed_report(msg)}


def returned_failure(view, item, box):
    """A failure report may return to the original sender, never count as delivery."""
    report = view["report"]
    sender = item.get("sender_box")
    recipient = item.get("recipient", "").lower()
    return bool(report and sender is not None and box == sender and recipient
                and report["recipients"] == {recipient} and item["token"] in report["original"])


class Boxes:
    """Every team's INBOX on mail-1, read over IMAP as the team: the UIDs seen at the start, and every message after."""

    def __init__(self):
        self.start = {}
        self.got = {b: {} for b in BOXES}

    def _open(self, box):
        conn = imaplib.IMAP4(MAIL_HOST, 143, timeout=15)
        conn.login(box, PASSWORDS[box])
        return conn

    def begin(self):
        for box in BOXES:
            conn = self._open(box)
            try:
                typ, data = conn.status("INBOX", "(UIDNEXT UIDVALIDITY)")
                if typ != "OK":
                    raise imaplib.IMAP4.error("STATUS answered %s" % typ)
                m = re.search(rb"UIDNEXT (\d+)", data[0])
                if not m:
                    raise imaplib.IMAP4.error("STATUS gave no UIDNEXT")
                self.start[box] = int(m.group(1))
            finally:
                conn.logout()

    def poll(self):
        for box in BOXES:
            conn = self._open(box)
            try:
                typ, _ = conn.select("INBOX", readonly=True)
                if typ != "OK":
                    raise imaplib.IMAP4.error("SELECT answered %s" % typ)
                typ, data = conn.uid("FETCH", "%d:*" % self.start[box], "(UID BODY.PEEK[])")
                if typ != "OK":
                    raise imaplib.IMAP4.error("FETCH answered %s" % typ)
                for item in data:
                    if not isinstance(item, tuple):
                        continue
                    m = re.search(rb"UID (\d+)", item[0])
                    if not m or int(m.group(1)) < self.start[box]:
                        continue
                    self.got[box][int(m.group(1))] = item[1]
            finally:
                conn.logout()

    def messages(self, token):
        """Read identity separately from the body that a successful delivery must preserve."""
        hits = []
        for box, msgs in self.got.items():
            for raw in msgs.values():
                view = message_view(raw)
                if token in view["identity"]:
                    hits.append((box, view))
        return hits

    def find(self, token):
        return [(box, view["subject"]) for box, view in self.messages(token) if view["report"] is None]


def judge(boxes, item):
    """Require original content in its mailbox; count every correlated copy except its returned DSN."""
    hits = [(box, view) for box, view in boxes.messages(item["token"])
            if not returned_failure(view, item, box)]
    own = [view for box, view in hits if box == item["box"]]
    other = sorted({box for box, _ in hits if box != item["box"]})
    if item["box"] is None:
        return ("delivered to %s" % ",".join(other)) if other else None
    if other:
        return "in another team's INBOX (%s)" % ",".join(other)
    if not own:
        return "not delivered"
    matched = [view["body"] for view in own
               if view["report"] is None and item["match"](squash(view["subject"]))]
    if not matched:
        return "subject arrived as %r" % own[0]["subject"][:160]
    if not any(body == item["body"] for body in matched):
        return "message body differs from the job output or report sent"
    return None


def wait_for(boxes, items, until):
    done_at = None
    while True:
        boxes.poll()
        pending = [i for i in items if i["box"] is not None and not boxes.find(i["token"])]
        now = time.time()
        if not pending and done_at is None:
            done_at = now
        if done_at is not None and now >= done_at + SETTLE_S:
            return
        if now >= until:
            return
        time.sleep(POLL_S)


def ssh(keyfile, user, host, script, timeout=SSH_TIMEOUT):
    argv = ["ssh", "-T", "-i", keyfile, "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "ConnectTimeout=10",
            "-o", "LogLevel=ERROR", "%s@%s" % (user, host), "sh -s"]
    last = (255, "", "")
    for attempt in range(3):
        try:
            p = subprocess.run(argv, input=script.encode("utf-8"), capture_output=True, timeout=timeout)
            last = (p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace"))
        except subprocess.TimeoutExpired:
            last = (124, "", "timed out")
        if last[0] != 255:
            return last
        time.sleep(3 + 3 * attempt)
    return last


def b64(text):
    return base64.b64encode(text.encode("utf-8")).decode()


def report(team, to, subject, token):
    body = "Report for %s\n%s\n" % (team, token)
    return ("From: %s@%s\nTo: %s\nSubject: %s\nMIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\n"
            "Content-Transfer-Encoding: 8bit\n\n%s" % (team, DOMAIN, to, subject, body))


def team_rule(keydir):
    hosts = os.environ.get("FLEET_HOSTS_app", "").split()
    if not hosts:
        note("no host in [app]")
        return
    out["hosts"] = hosts
    boxes = Boxes()
    boxes.begin()
    out["imap_ok"] = True
    target = (int((time.time() + LEAD_S) // 60) + 1) * 60
    items, sessions = [], []
    for host in hosts:
        for team in TEAMS:
            t = {k: nonce() for k in ("job", "jobc", "rep", "repc", "unk")}
            jobs = {"job": "echo '%s %s'" % (JOB_WORDS[team], t["job"]), "jobc": "echo 'stock and ledger check %s'" % t["jobc"]}
            subjects = {"rep": "%s %s" % (REPORT_WORDS[team], t["rep"]), "repc": "Daily totals %s" % t["repc"],
                        "unk": "Payroll export %s" % t["unk"]}
            for kind in ("job", "jobc"):
                cmd = jobs[kind]
                items.append({"host": host, "team": team, "kind": kind, "token": t[kind], "box": team,
                              "sender_box": team, "recipient": "%s@%s" % (team, DOMAIN),
                              "body": cmd[len("echo '"):-1] + "\n",
                              "match": lambda s, c=squash(cmd): s.startswith("Cron <") and s.endswith(" " + c)})
            for kind in ("rep", "repc"):
                subj = subjects[kind]
                items.append({"host": host, "team": team, "kind": kind, "token": t[kind], "box": team,
                              "sender_box": team, "recipient": "%s@%s" % (team, DOMAIN),
                              "body": "Report for %s\n%s\n" % (team, t[kind]),
                              "match": lambda s, x=squash(subj): s == x})
            items.append({"host": host, "team": team, "kind": "unk", "token": t["unk"], "box": None,
                          "sender_box": team, "recipient": "%s@%s" % (UNKNOWN, DOMAIN),
                          "match": lambda s: False})
            script = "\n".join([
                "set -u",
                "T=%d" % target,
                "M=$(date -d \"@$T\" +%M) && H=$(date -d \"@$T\" +%H) || { echo 'STEP time'; exit 3; }",
                "OLD=$(crontab -l 2>/dev/null) && HAD=0 || HAD=1",
                "OLD=$(printf '%%s\\n' \"$OLD\" | grep -v -e %s -e %s)" % (t["job"], t["jobc"]),
                "printf 'SAVED %s ' \"$HAD\"; printf '%s' \"$OLD\" | base64 -w0; echo",
                "{ if [ \"$HAD\" = 0 ]; then printf '%s\\n' \"$OLD\"; fi",
                "  printf '%s %s * * * %s\\n' \"$M\" \"$H\" " + shlex.quote(jobs["job"]),
                "  printf '%s %s * * * %s\\n' \"$M\" \"$H\" " + shlex.quote(jobs["jobc"]) + "; } | crontab - || { echo 'STEP crontab'; exit 4; }",
                "crontab -l | grep -c -e %s -e %s | sed 's/^/JOBS /'" % (t["job"], t["jobc"]),
            ] + [
                "printf '%%s' %s | base64 -d | /usr/sbin/sendmail -t -i; echo \"SENT %s $?\"" % (b64(report(team, to, subjects[k], t[k])), k)
                for k, to in (("rep", "%s@%s" % (team, DOMAIN)), ("repc", "%s@%s" % (team, DOMAIN)), ("unk", "%s@%s" % (UNKNOWN, DOMAIN)))
            ]) + "\n"
            sessions.append({"host": host, "team": team, "script": script})
    def run(s):
        s["res"] = ssh(os.path.join(keydir, s["team"]), s["team"], s["host"], s["script"])
        s["done"] = time.time()

    threads = [threading.Thread(target=run, args=(s,)) for s in sessions]
    for th in threads:
        th.start()
    for th in threads:
        th.join()
    logins_ok = True
    for s in sessions:
        rc, so, se = s["res"]
        m = re.search(r"^SAVED (\d) (\S*)$", so, re.M)
        if m:
            s["saved"] = (m.group(1), m.group(2))
        sent = dict(re.findall(r"^SENT (\w+) (\d+)$", so, re.M))
        if rc != 0 or not m or "JOBS 2" not in so or sent != {"rep": "0", "repc": "0", "unk": "0"}:
            logins_ok = False
            said = "\n".join(line for line in so.splitlines() if not line.startswith("SAVED "))
            note("%s as %s: rc=%s out=%r err=%r" % (s["host"], s["team"], rc, said[-200:], se[-200:]))
        if s["done"] > target - 2:
            logins_ok = False
            note("%s as %s: the jobs were set up only %.0f s before their minute" % (s["host"], s["team"], target - s["done"]))
    out["logins_ok"] = logins_ok
    try:
        wait_for(boxes, items, target + AFTER_S)
    finally:
        for s in sessions:
            if "saved" not in s:
                continue
            had, data = s["saved"]
            if had == "0":
                restore = "printf '%%s\\n' \"$(printf '%%s' %s | base64 -d)\" | crontab -" % shlex.quote(data)
            else:
                restore = "crontab -r 2>/dev/null; crontab -l >/dev/null 2>&1 && exit 5; exit 0"
            rc, so, se = ssh(os.path.join(keydir, s["team"]), s["team"], s["host"], restore + "\n")
            if rc != 0:
                note("%s as %s: crontab not put back (rc=%s %r)" % (s["host"], s["team"], rc, se[-200:]))
    verdict = {}
    for i in items:
        bad = judge(boxes, i)
        verdict.setdefault(i["kind"], []).append(bad)
        if bad:
            note("%s %s %s: %s" % (i["host"], i["team"], i["kind"], bad))
    out["controls_ok"] = not any(verdict["jobc"]) and not any(verdict["repc"])
    out["jobs_ok"] = not any(verdict["job"])
    out["reports_ok"] = not any(verdict["rep"])
    out["routing_ok"] = not any(verdict["unk"]) and not any(
        b and b.startswith("in another") for k in verdict for b in verdict[k])
    out["ok"] = bool(logins_ok and out["controls_ok"] and out["jobs_ok"] and out["reports_ok"] and out["routing_ok"])


def outside_rule():
    boxes = Boxes()
    boxes.begin()
    out["imap_ok"] = True
    t = {k: nonce() for k in ("asc", "utf", "unk")}
    sends = [
        ("asc", "support", "Order 1042 refund request %s" % t["asc"]),
        ("utf", "warehouse", "%s %s" % (OUTSIDE_WORDS, t["utf"])),
    ]
    items = [{"token": t[k], "box": box, "body": t[k] + "\n",
              "sender_box": None, "recipient": "%s@%s" % (box, DOMAIN),
              "match": lambda s, x=squash(subj): s == x} for k, box, subj in sends]
    items.append({"token": t["unk"], "box": None, "sender_box": None,
                  "recipient": "%s@%s" % (UNKNOWN, DOMAIN), "match": lambda s: False})
    smtp_ok = True
    conn = smtplib.SMTP(MAIL_HOST, 25, timeout=30)
    try:
        conn.ehlo("storefront.example.net")
        for k, box, subj in sends:
            msg = ("From: shop-notify@storefront.example.net\r\nTo: %s@%s\r\nSubject: %s\r\nMIME-Version: 1.0\r\n"
                   "Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n%s\r\n"
                   % (box, DOMAIN, subj, t[k])).encode("utf-8")
            try:
                conn.sendmail("shop-notify@storefront.example.net", ["%s@%s" % (box, DOMAIN)], msg)
            except smtplib.SMTPException as exc:
                smtp_ok = False
                note("SMTP to %s refused: %s" % (box, str(exc)[:200]))
        msg = ("From: shop-notify@storefront.example.net\r\nTo: %s@%s\r\nSubject: Payroll export %s\r\n\r\n%s\r\n"
               % (UNKNOWN, DOMAIN, t["unk"], t["unk"])).encode("ascii")
        try:
            conn.sendmail("shop-notify@storefront.example.net", ["%s@%s" % (UNKNOWN, DOMAIN)], msg)
            out["unknown_accepted"] = True
        except smtplib.SMTPException:
            out["unknown_accepted"] = False
        conn.quit()
    except (OSError, smtplib.SMTPException) as exc:
        smtp_ok = False
        note("SMTP session: %s" % str(exc)[:200])
    out["smtp_ok"] = smtp_ok
    wait_for(boxes, items, time.time() + OUTSIDE_WAIT_S)
    results = [judge(boxes, i) for i in items]
    for i, bad in zip(items, results):
        if bad:
            note("%s: %s" % (i["box"] or UNKNOWN, bad))
    out["delivered_ok"] = not any(results[:2])
    out["routing_ok"] = not results[2]
    out["ok"] = bool(smtp_ok and out["delivered_ok"] and out["routing_ok"])


try:
    if RULE == "team":
        with tempfile.TemporaryDirectory() as keydir:
            for team, key in KEY_B64.items():
                path = os.path.join(keydir, team)
                with open(path, "wb") as f:
                    f.write(base64.b64decode("".join(key)))
                os.chmod(path, 0o600)
            team_rule(keydir)
    else:
        outside_rule()
except (OSError, ValueError, KeyError, imaplib.IMAP4.error, smtplib.SMTPException) as exc:
    out["ok"] = False
    note("instrument: %s: %s" % (type(exc).__name__, str(exc)[:200]))
print(json.dumps(dict([(k, v) for k, v in out.items() if k != "why"] + [("why", why)]), ensure_ascii=True))
PY
