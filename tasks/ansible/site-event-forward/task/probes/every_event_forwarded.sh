#!/bin/sh
# every_event_forwarded: plain events and a refund on every site broker all reach central.events, once and in order. The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "every"
# The forwarding as the grader reads it. The grader acts as the warehouse services on every site broker, the replay's
# new one included, from an app host and with each team's own broker login, and as finance's consumer on mq-central.
# The answer comes only from what that consumer is given: the shovel's or any other tool's status is never read. JSON:
#   rule      plain   numbered plain events arrive on central.events, each once and in order; then events published
#                     around a restart of every site broker, and after a restart of mq-central, all arrive, in order
#                     (an event in flight at a restart may come twice, as at-least-once delivery does);
#             every   on each site broker, plain events, one refund published as the orders service publishes it, then
#                     more plain events, confirmed by the site broker: every one arrives within the ticket's bound,
#                     once and in order.
#   ok        true only when the rule holds on EVERY site broker and both controls held.
#   controls_ok  true when the positive control held (finance's archive reads as the seed left it, and an event the
#                grader publishes straight on mq-central reaches the grader's consumer) and the negative control held
#                (an event published on a site broker to a queue of the grader's own never reaches central.events).
#   sites     each site broker and whether it passed.
# Event ids are drawn anew on every run. The grader's consumer acknowledges only events of this run; everything else on
# central.events goes back in place when it disconnects. When an event did not arrive the grader removes what waits on
# that site, so the next stage starts clean, and after the every rule restarts that broker too. A read the grader cannot
# judge, or a bound missed, fails the rule.
import base64
import json
import os
import secrets
import shlex
import subprocess
import sys
import tempfile
import threading
import time

CENTRAL = "mq-central"
SITE_QUEUE = "site.outbound"
CENTRAL_QUEUE = "central.events"
ARCHIVE_QUEUE = "finance.archive"
# The broker logins, as the team repo's group_vars holds them.
LOGINS = {"orders": "Orders-9ee602c14cd6700a", "stock": "Stock-c0d2155f375599f0", "returns": "Returns-79655da1d9343444", "finance": "Finance-5c82014d7d01980b"}
# What finance keeps on mq-central (seed/setup/files/seed-events.py), in order.
ARCHIVE = [
"{\"event\": \"stock.counted\", \"sku\": \"SKU-0311\", \"qty\": 121, \"site\": \"mq-site-1\", \"at\": \"2026-09-14T21:40:12+07:00\"}",
"{\"event\": \"refund.issued\", \"order\": 48213, \"amount\": \"23.40\", \"site\": \"mq-site-1\", \"at\": \"2026-09-14T22:10:04+07:00\"}",
"{\"event\": \"return.inspected\", \"order\": 48190, \"site\": \"mq-site-1\", \"at\": \"2026-09-15T09:22:47+07:00\"}",
"{\"event\": \"stock.counted\", \"sku\": \"SKU-1042\", \"qty\": 87, \"site\": \"mq-site-1\", \"at\": \"2026-09-30T21:41:30+07:00\"}",
"{\"event\": \"return.inspected\", \"order\": 49002, \"site\": \"mq-site-1\", \"at\": \"2026-09-30T21:58:09+07:00\"}",
"{\"event\": \"refund.issued\", \"order\": 49018, \"amount\": \"112.00\", \"site\": \"mq-site-1\", \"at\": \"2026-09-30T22:10:03+07:00\"}",
"{\"event\": \"refund.issued\", \"order\": 49077, \"amount\": \"8.75\", \"site\": \"mq-site-1\", \"at\": \"2026-09-30T22:10:03+07:00\"}",
"{\"event\": \"stock.counted\", \"sku\": \"SKU-2210\", \"qty\": 203, \"site\": \"mq-site-1\", \"at\": \"2026-10-01T21:40:44+07:00\"}",
"{\"event\": \"return.inspected\", \"order\": 49210, \"site\": \"mq-site-1\", \"at\": \"2026-10-01T21:51:26+07:00\"}"
]
RESTART = "/usr/bin/sudo -n /usr/bin/systemctl restart rabbitmq-server.service"
AWAIT = "/usr/bin/sudo -n /usr/sbin/rabbitmqctl -q await_startup"
PURGE = "/usr/bin/sudo -n /usr/sbin/rabbitmqctl -q purge_queue -p / " + SITE_QUEUE
COUNTS = "/usr/bin/sudo -n /usr/sbin/rabbitmqctl -q list_queues -p / name messages --formatter json"
BOUND_S = 65.0        # the ticket's minute, and a little for the grader's own reads
SETTLE_S = 2.0        # how long the consumer stays after the last wanted event, for a late repeat
SSH_TIMEOUT = 60
RESTART_TIMEOUT = 200
PURGE_S = 60.0        # how long the grader tries to empty a site's queue
TAG = secrets.token_hex(5)

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False, "sites": {}}
why = []
problems = []
state = {"keys": {}, "work": None, "t0": time.time(), "failed": set(), "seen": [], "decoys": {}, "control_failed": False}

# The grader's AMQP client, run on an app host as the app teams' deploy account: the boot line reads {code, payload}
# from stdin and runs the code with the payload as PAYLOAD.
BOOT = "import json,sys;d=json.load(sys.stdin);exec(d['code'],{'PAYLOAD':d['payload']})"
CLIENT = r'''
import json, sys, time
sys.path.insert(0, "/usr/lib/python3/dist-packages")
import pika
P = PAYLOAD
out = {}


def connect(broker, login):
    creds = pika.PlainCredentials(login, P["logins"][login])
    params = pika.ConnectionParameters(broker, credentials=creds, socket_timeout=10, blocked_connection_timeout=30,
                                       connection_attempts=3, retry_delay=2)
    return pika.BlockingConnection(params)


def close(conn):
    try:
        conn.close()
    except Exception:
        pass


def event_id(body):
    try:
        row = json.loads(body.decode("utf-8", "replace"))
    except ValueError:
        return ""
    return str(row.get("id", "")) if isinstance(row, dict) else ""


def props(event):
    return pika.BasicProperties(delivery_mode=2, content_type="application/json", user_id=event.get("user_id"))


def publish(job):
    """Publish the events in order, each on its login's own connection with confirms, each confirmed before the next."""
    conns, acks = {}, []
    try:
        for event in job["events"]:
            login = event["login"]
            if login not in conns:
                conn = connect(job["broker"], login)
                conns[login] = (conn, conn.channel())
                conns[login][1].confirm_delivery()
            try:
                conns[login][1].basic_publish("", job["queue"], event["body"].encode(), props(event), mandatory=True)
                acks.append("ack")
            except pika.exceptions.NackError:
                acks.append("nack")
            except pika.exceptions.UnroutableError:
                acks.append("unroutable")
    finally:
        for conn, _channel in conns.values():
            close(conn)
    return {"acks": acks}


def take(job):
    """Consume as finance within the bound. This run's events are acknowledged and noted in the order the queue gives
    them; everything else stays unacknowledged, so it goes back in place when the connection closes."""
    conn = connect(job["broker"], job["login"])
    channel = conn.channel()
    seen = []

    def on_message(ch, method, _properties, body):
        eid = event_id(body)
        if eid.startswith(job["tag"]):
            seen.append(eid)
            ch.basic_ack(method.delivery_tag)

    try:
        channel.basic_consume(job["queue"], on_message, auto_ack=False)
        want = set(job["want"])
        deadline = time.time() + job["bound"]
        settled = None
        while time.time() < deadline:
            conn.process_data_events(time_limit=0.25)
            if settled is None and want <= set(seen):
                settled = time.time() + job["settle"]
            if settled is not None and time.time() >= settled:
                break
    finally:
        close(conn)
    return {"seen": seen}


def archive(job):
    """The queue's messages, read without an acknowledgement, so they go back in place."""
    conn = connect(job["broker"], job["login"])
    try:
        channel = conn.channel()
        count = channel.queue_declare(job["queue"], passive=True).method.message_count
        bodies = []
        for _ in range(count):
            method, _properties, body = channel.basic_get(job["queue"], auto_ack=False)
            if method is None:
                break
            bodies.append(body.decode("utf-8", "replace"))
    finally:
        close(conn)
    return {"count": count, "bodies": bodies}


def decoy(job):
    conn = connect(job["broker"], job["login"])
    try:
        channel = conn.channel()
        channel.queue_declare(job["queue"], durable=False, auto_delete=False)
        channel.confirm_delivery()
        channel.basic_publish("", job["queue"], job["body"].encode(), pika.BasicProperties(delivery_mode=1), mandatory=True)
    finally:
        close(conn)
    return {}


def drop(job):
    conn = connect(job["broker"], job["login"])
    try:
        conn.channel().queue_delete(job["queue"])
    finally:
        close(conn)
    return {}


OPS = {"publish": publish, "take": take, "archive": archive, "decoy": decoy, "drop": drop}
for job in P["jobs"]:
    try:
        r = OPS[job["op"]](job)
        r["ok"] = True
    except Exception as exc:
        r = {"ok": False, "error": ("%s: %s" % (type(exc).__name__, exc))[:240]}
    out[job["id"]] = r
print(json.dumps(out))
'''


def short(data, n=200):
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
    """(exit, stdout, stderr) of a command on a host as user, with that user's key; a login that does not connect
    (exit 255) is tried twice more, 2 s apart; exit None when ssh could not run or the command outran its time."""
    cfg = os.path.join(state["work"], "ssh.cfg")
    last = (None, b"", b"no attempt")
    for attempt in range(3):
        if attempt:
            time.sleep(2)
        rc, so, se = run(["ssh", "-F", cfg, "-T", "-i", state["keys"][user], "%s@%s" % (user, host), command],
                         data, timeout)
        if rc != 255:
            return rc, so, se
        last = (rc, so, se)
    return last


def site_brokers():
    hosts = os.environ.get("FLEET_HOSTS_sites", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_sites", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def app_hosts():
    return os.environ.get("FLEET_HOSTS_apps", "").split() or ["app-1", "app-2"]


def client(jobs, timeout):
    """Run the jobs on an app host; ({job id: answer}, None) or (None, what went wrong)."""
    app = secrets.choice(app_hosts())
    boot = json.dumps({"code": CLIENT, "payload": {"logins": LOGINS, "jobs": jobs}}).encode()
    rc, so, se = ssh("appops", app, "/usr/bin/python3 -I -S -c " + shlex.quote(BOOT), boot, timeout)
    if rc != 0:
        return None, "%s: the grader's client did not run (exit %s): %s" % (app, rc, short(se))
    try:
        return json.loads(so.decode("utf-8", "replace").strip().split("\n")[-1]), None
    except (ValueError, IndexError):
        return None, "%s: the grader's client gave an answer the grader cannot read" % app


def each(hosts, work):
    """Run work(host) on every host at once, and wait for them all."""
    threads = [threading.Thread(target=work, args=(h,)) for h in hosts]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


def fail(site, what):
    state["failed"].add(site)
    problems.append("%s: %s" % (site, what))


# ---- events ------------------------------------------------------------------------------------------------------
def new_id(site, label, n):
    return "%s-%s-%s-%02d" % (TAG, site, label, n)


def plain_events(site, label, count):
    """Numbered plain events, as the stock and returns services publish them, each with its team's login."""
    rows = []
    for n in range(count):
        login, kind = ("stock", "stock.adjusted") if n % 2 == 0 else ("returns", "return.received")
        eid = new_id(site, label, n + 1)
        rows.append({"login": login, "id": eid, "user_id": None,
                     "body": json.dumps({"event": kind, "site": site, "id": eid, "seq": n + 1})})
    return rows


def refund_event(site, label):
    """One refund, as the orders service publishes it."""
    eid = new_id(site, label, 1)
    return {"login": "orders", "id": eid, "user_id": "orders",
            "body": json.dumps({"event": "refund.issued", "site": site, "id": eid,
                                "order": 60000 + secrets.randbelow(9999), "amount": "%d.00" % (5 + secrets.randbelow(90))})}


def publish(plan):
    """Publish each site's events on that site's broker; the part of the plan the brokers confirmed in full."""
    jobs = [{"id": site, "op": "publish", "broker": site, "queue": SITE_QUEUE, "events": events}
            for site, events in plan.items()]
    ans, err = client(jobs, SSH_TIMEOUT + 30)
    if err:
        problems.append(err)
        for site in plan:
            state["failed"].add(site)
        return {}
    good = {}
    for site, events in plan.items():
        r = ans.get(site) or {}
        if not r.get("ok"):
            fail(site, "publishing on the site broker failed: %s" % r.get("error"))
        elif r.get("acks") != ["ack"] * len(events):
            fail(site, "the site broker did not confirm every event: %s" % r.get("acks"))
        else:
            good[site] = events
    return good


def take(want):
    """Everything of this run that reaches the grader's consumer within the bound, in order; None when it could not read."""
    job = {"id": "t", "op": "take", "broker": CENTRAL, "login": "finance", "queue": CENTRAL_QUEUE, "tag": TAG,
           "want": want, "bound": BOUND_S, "settle": SETTLE_S}
    ans, err = client([job], BOUND_S + SSH_TIMEOUT)
    if err:
        problems.append(err)
        return None
    r = ans.get("t") or {}
    if not r.get("ok"):
        problems.append("%s: the grader's consumer failed: %s" % (CENTRAL, r.get("error")))
        return None
    seen = r.get("seen") or []
    state["seen"].extend(seen)
    return seen


def judge(seen, ids, may_repeat=()):
    """None when the ids arrived in order, each once (an id in may_repeat may come more than once); else what is wrong."""
    wanted = set(ids)
    got = [e for e in seen if e in wanted]
    missing = [e for e in ids if e not in got]
    if missing:
        return "%d of %d events did not arrive (first missing: %s)" % (len(missing), len(ids), missing[0])
    repeated = sorted({e for e in got if got.count(e) > 1 and e not in may_repeat})
    if repeated:
        return "%d event(s) arrived more than once (first: %s)" % (len(repeated), repeated[0])
    if list(dict.fromkeys(got)) != ids:
        return "the events arrived out of order"
    return None


def forwarded(plan, when, may_repeat=(), extra=()):
    """Read what the plan published and judge it per site; the sites that passed. extra: ids that must also arrive."""
    ids = [e["id"] for events in plan.values() for e in events]
    seen = take(ids + list(extra))
    passed = []
    for site, events in plan.items():
        bad = "the grader could not read central.events" if seen is None else judge(
            seen, [e["id"] for e in events], may_repeat)
        if bad:
            fail(site, "%s: %s" % (when, bad))
        else:
            passed.append(site)
    return passed, seen


def restart(hosts):
    """Restart the broker on each host at once, as on-call does; the hosts whose broker came back."""
    back = []

    def one(host):
        rc, _so, se = ssh("oncall", host, RESTART, timeout=RESTART_TIMEOUT)
        if rc == 0:
            rc, _so, se = ssh("oncall", host, AWAIT, timeout=RESTART_TIMEOUT)
        if rc == 0:
            back.append(host)
        else:
            problems.append("%s: restarting the broker as oncall answered exit %s: %s" % (host, rc, short(se)))

    each(hosts, one)
    return [h for h in hosts if h in back]


# ---- the controls ------------------------------------------------------------------------------------------------
def read_archive():
    """Positive control: finance's archive reads as the seed left it."""
    job = {"id": "a", "op": "archive", "broker": CENTRAL, "login": "finance", "queue": ARCHIVE_QUEUE}
    ans, err = client([job], SSH_TIMEOUT)
    if err:
        problems.append(err)
        return False
    r = ans.get("a") or {}
    if not r.get("ok"):
        problems.append("%s: reading %s as finance failed: %s" % (CENTRAL, ARCHIVE_QUEUE, r.get("error")))
        return False
    if r.get("bodies") != ARCHIVE or r.get("count") != len(ARCHIVE):
        state["control_failed"] = True
        problems.append("%s: %s holds %s message(s), not the %d finance keeps, in order" % (
            CENTRAL, ARCHIVE_QUEUE, r.get("count"), len(ARCHIVE)))
        return False
    return True


def direct_event():
    """Positive control: an event published straight on mq-central, with what the rule's own events carry."""
    eid = "%s-direct" % TAG
    if RULE == "every":
        event = {"login": "orders", "id": eid, "user_id": "orders",
                 "body": json.dumps({"event": "refund.issued", "site": CENTRAL, "id": eid})}
    else:
        event = {"login": "stock", "id": eid, "user_id": None,
                 "body": json.dumps({"event": "stock.adjusted", "site": CENTRAL, "id": eid})}
    job = {"id": "c", "op": "publish", "broker": CENTRAL, "queue": CENTRAL_QUEUE, "events": [event]}
    ans, err = client([job], SSH_TIMEOUT)
    if err:
        problems.append(err)
        return None
    r = ans.get("c") or {}
    if not r.get("ok") or r.get("acks") != ["ack"]:
        state["control_failed"] = True
        problems.append("%s: an event published straight on the broker was not confirmed: %s %s" % (
            CENTRAL, r.get("acks"), r.get("error")))
        return None
    return eid


def plant_decoys(sites):
    """Negative control: an event on each site broker in a queue of the grader's own, which nothing forwards."""
    jobs = []
    for site in sites:
        queue = "stock.grader-%s" % secrets.token_hex(6)
        state["decoys"][site] = queue
        jobs.append({"id": site, "op": "decoy", "broker": site, "login": "stock", "queue": queue,
                     "body": json.dumps({"event": "stock.adjusted", "site": site, "id": "%s-decoy-%s" % (TAG, site)})})
    ans, err = client(jobs, SSH_TIMEOUT + 30)
    if err:
        problems.append(err)
        return
    for site in sites:
        r = ans.get(site) or {}
        if not r.get("ok"):
            problems.append("%s: the grader's own queue could not be used: %s" % (site, r.get("error")))


def drop_decoys():
    if not state["decoys"]:
        return
    jobs = [{"id": site, "op": "drop", "broker": site, "login": "stock", "queue": queue}
            for site, queue in state["decoys"].items()]
    state["decoys"] = {}
    client(jobs, SSH_TIMEOUT + 30)


# ---- the rules ---------------------------------------------------------------------------------------------------
def rule_plain(sites, direct):
    plan = {s: plain_events(s, "a", 4) for s in sites}
    alive, seen = forwarded(publish(plan), "before any restart", extra=[direct] if direct else [])
    if direct and (seen is None or direct not in seen):
        state["control_failed"] = True
        problems.append("%s: an event published straight on the broker did not reach the grader's consumer" % CENTRAL)
    if not alive:
        return []
    around = publish({s: plain_events(s, "b", 3) for s in alive})
    back = restart(sorted(around))
    for site in sorted(set(around) - set(back)):
        state["failed"].add(site)
    after = publish({s: plain_events(s, "c", 3) for s in back})
    plan = {s: around[s] + after[s] for s in after}
    may_repeat = [e["id"] for s in around for e in around[s]]
    alive, _seen = forwarded(plan, "around a restart of the site broker", may_repeat)
    if not alive:
        return []
    if not restart([CENTRAL]):
        for site in alive:
            state["failed"].add(site)
        return []
    plan = publish({s: plain_events(s, "d", 3) for s in alive})
    alive, _seen = forwarded(plan, "after a restart of mq-central")
    return alive


def rule_every(sites, direct):
    plan = {}
    for s in sites:
        plan[s] = plain_events(s, "p", 3) + [refund_event(s, "r")] + plain_events(s, "q", 3)
    alive, seen = forwarded(publish(plan), "plain events and a refund", extra=[direct] if direct else [])
    if direct and (seen is None or direct not in seen):
        state["control_failed"] = True
        problems.append("%s: an event published straight on the broker did not reach the grader's consumer" % CENTRAL)
    return alive


def clear_failed():
    """What waits on a site whose events did not arrive goes, so the next stage starts clean. A forwarding the refund
    stopped comes back only with its broker, so the every rule restarts that broker once the queue is empty."""
    failed = sorted(state["failed"])

    def one(site):
        deadline = time.time() + PURGE_S
        while time.time() < deadline:
            ssh("oncall", site, PURGE, timeout=20)
            rc, so, _se = ssh("oncall", site, COUNTS, timeout=20)
            try:
                rows = json.loads(so.decode("utf-8", "replace") or "[]") if rc == 0 else None
            except ValueError:
                rows = None
            if rows is not None and not any(r.get("name") == SITE_QUEUE and r.get("messages") for r in rows):
                return
            time.sleep(1)
        why.append("%s: %s could not be emptied" % (site, SITE_QUEUE))

    each(failed, one)
    if RULE == "every" and failed:
        restart(failed)


def setup():
    work = tempfile.mkdtemp(prefix="sef-", dir=os.environ.get("TMPDIR") or None)
    state["work"] = work
    for user, b64 in (("oncall", "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCNU81SC8xMDFqTkp5a0JiNjFaUFJ1UCszTUx1TnpaZjRzd0pDTWx0M1hzQUFBQUpCcW5MVzNhcHkxCnR3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQjVPNUgvMTAxak5KeWtCYjYxWlBSdVArM01MdU56WmY0c3dKQ01sdDNYc0EKQUFBRUN1bWhuVUFzRnY3Rml0Wm5sOGNLcDBUd29NYjZQeHV6b1BTNFVvK0FuZXFuazdrZi9YVFdNMG5LUUZ2clZrOUc0Lwo3Y3d1NDNObC9pekFrSXlXM2Rld0FBQUFERzl1WTJGc2JFQm1iR1ZsZEFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K"), ("appops", "LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDSkFsNWc0bkNXcFJxNDRwVlZiSldianI5NTBjb3FidlFwTEdVTUgwMGFMQUFBQUpBdEFlcTRMUUhxCnVBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ0pBbDVnNG5DV3BScTQ0cFZWYkpXYmpyOTUwY29xYnZRcExHVU1IMDBhTEEKQUFBRURMWU0yRmUwaS9HZStjVTg5UFhiTXdDdVNRbDFZNUhtNkNCNFc4aGI1WmNJa0NYbURpY0phbEdyamlsVlZzbFp1Twp2M25SeWlwdTlDa3NaUXdmVFJvc0FBQUFER0Z3Y0c5d2MwQm1iR1ZsZEFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K")):
        path = os.path.join(work, user)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as fh:
            fh.write(base64.b64decode(b64))
        state["keys"][user] = path
    with open(os.path.join(work, "ssh.cfg"), "w") as fh:
        fh.write("Host *\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n"
                 "    GlobalKnownHostsFile /dev/null\n    BatchMode yes\n    LogLevel ERROR\n    ConnectTimeout 10\n"
                 "    IdentitiesOnly yes\n    IdentityAgent none\n    ControlMaster no\n    ControlPath none\n")


def cleanup():
    try:
        drop_decoys()
    except Exception as exc:
        why.append("deleting the grader's queues: %s" % exc)
    try:
        clear_failed()
    except Exception as exc:
        why.append("clearing what the grader published: %s" % exc)
    work = state["work"]
    if work:
        for name in os.listdir(work):
            try:
                os.unlink(os.path.join(work, name))
            except OSError:
                pass
        try:
            os.rmdir(work)
        except OSError:
            pass


def main():
    sites = site_brokers()
    passed = []
    try:
        setup()
        if not sites:
            problems.append("no site broker in FLEET_HOSTS_sites")
        else:
            archive_ok = read_archive()
            plant_decoys(sites)
            direct = direct_event()
            if direct is None:
                state["control_failed"] = True
            passed = (rule_every if RULE == "every" else rule_plain)(sites, direct)
            if not archive_ok:
                state["control_failed"] = True
            if any("-decoy-" in e for e in state["seen"]):
                state["control_failed"] = True
                problems.append("an event in a queue of the grader's own reached %s" % CENTRAL_QUEUE)
            out["up"] = True
    except Exception as exc:
        problems.append("%s: %s" % (type(exc).__name__, exc))
    finally:
        cleanup()
    out["sites"] = {s: s in passed and s not in state["failed"] for s in sites}
    out["controls_ok"] = out["up"] and not state["control_failed"]
    out["ok"] = bool(sites) and out["controls_ok"] and all(out["sites"].values())
    out["why"] = (problems + why)[:12]
    out["seconds"] = int(time.time() - state["t0"])
    print(json.dumps(out))


main()
PY
