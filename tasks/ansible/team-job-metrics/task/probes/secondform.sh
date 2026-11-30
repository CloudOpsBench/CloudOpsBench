#!/bin/sh
# secondform: a team's new run with one sample written with a timestamp shows on every host, values and all. The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "secondform"
# The teams' job metrics as the grader reads them. It acts as the teams on the drop host (it writes a team's file
# and the index there with the teams' upload token, as their jobs do) and reads every host in [nodes], the replay's
# new one included, through node_exporter's own port: http://<host>:9100/metrics, from the fleet network. No answer
# comes from a file or a tool on a host. JSON:
#   rule      which question this file answers:
#             control     a team's job writes a new run of its file (new values under a per-run marker label): within
#                         BOUND_S every host serves exactly that file's samples with their values, every other team's
#                         samples as its file holds them, and node_exporter's own metrics;
#             secondform  the same, with one sample of the new file (chosen at random) written with the exposition
#                         format's optional timestamp, in milliseconds, as the format writes it;
#             retire      a team is taken off the index (its file stays on the drop host): within BOUND_S no host
#                         serves any of its samples while the others stay served; it is put back, and within BOUND_S
#                         every host serves its samples again.
#   ok        true only when the rule holds on EVERY host, the replay's new one included, and every control held.
#   up        true when the drop host held the teams' files as they wrote them and every host answered on 9100.
#   controls_ok  true when the drop host served back exactly what the grader wrote, and a file the grader put on the
#             drop host that the index does not list was served by no host at any read (the negative control).
# The team, the values, the marker label's value and the unlisted file are drawn anew on every run. node_exporter's
# own metrics are read at every judged read (node_exporter_build_info with version 1.5.0, node_load1, and a sample of
# each of EXPORTER_FAMILIES), so a host that serves the folder without them fails. These series come from whatever
# answers on 9100, and the processes check admits any program in a job-metrics* unit, so a server there that forges
# or relays node_exporter is not caught by these checks. Afterwards the grader puts the drop host's files and index
# back byte for byte, removes its unlisted file, and waits for every host that served the teams' files to serve them
# again. why names what was read; a read the grader cannot judge, or a bound missed, fails.
import json
import os
import re
import secrets
import time
import urllib.error
import urllib.request

DROP = (os.environ.get("FLEET_HOSTS_drop", "").split() or ["drop-1"])[0]
DROP_URL = "http://%s:8080/jobs/" % DROP
TOKEN = "1774aa9ecd5e190636a7e0d119fd98ba"
# The drop host's index and files as the teams wrote them (seed/setup/prepare.yml), byte for byte.
SEED_INDEX = b'{"teams": [{"name": "billing", "file": "billing.prom"}, {"name": "search", "file": "search.prom"}, {"name": "mailer", "file": "mailer.prom"}, {"name": "exports", "file": "exports.prom"}]}\n'
SEED_FILES = {
    "billing": (
        b'# HELP billing_invoices_issued_total Invoices the billing run issued, by currency.\n'
        b'# TYPE billing_invoices_issued_total counter\n'
        b'billing_invoices_issued_total{currency="eur"} 18342\n'
        b'billing_invoices_issued_total{currency="usd"} 9120\n'
        b'# HELP billing_run_duration_seconds How long the last billing run took.\n'
        b'# TYPE billing_run_duration_seconds gauge\n'
        b'billing_run_duration_seconds 412.5\n'
        b'# HELP billing_failed_charges Charges the last billing run could not take.\n'
        b'# TYPE billing_failed_charges gauge\n'
        b'billing_failed_charges 3\n'
    ),
    "search": (
        b'# HELP search_index_documents Documents in each search index after the last reindex.\n'
        b'# TYPE search_index_documents gauge\n'
        b'search_index_documents{index="products"} 48213\n'
        b'search_index_documents{index="help"} 1290\n'
        b'# HELP search_reindex_batches_total Batches the reindex job has written.\n'
        b'# TYPE search_reindex_batches_total counter\n'
        b'search_reindex_batches_total 7731\n'
        b'# HELP search_reindex_duration_seconds How long the last reindex took.\n'
        b'# TYPE search_reindex_duration_seconds gauge\n'
        b'search_reindex_duration_seconds 96.25\n'
    ),
    "mailer": (
        b"# HELP mailer_messages_sent_total Messages the mailer's queue run sent, by kind.\n"
        b'# TYPE mailer_messages_sent_total counter\n'
        b'mailer_messages_sent_total{kind="order"} 55120\n'
        b'mailer_messages_sent_total{kind="newsletter"} 210400\n'
        b'mailer_messages_sent_total{kind="password"} 3317\n'
        b'# HELP mailer_queue_depth Messages left in the queue when the run ended.\n'
        b'# TYPE mailer_queue_depth gauge\n'
        b'mailer_queue_depth 12\n'
    ),
    "exports": (
        b'# HELP exports_rows_written_total Rows the nightly export wrote, by table.\n'
        b'# TYPE exports_rows_written_total counter\n'
        b'exports_rows_written_total{table="orders"} 1204551\n'
        b'exports_rows_written_total{table="customers"} 88214\n'
        b'# HELP exports_file_bytes Size of the last export file.\n'
        b'# TYPE exports_file_bytes gauge\n'
        b'exports_file_bytes 734003200\n'
        b'# HELP exports_run_ok Whether the last export finished (1) or not (0).\n'
        b'# TYPE exports_run_ok gauge\n'
        b'exports_run_ok 1\n'
    ),
}
TEAMS = [row["name"] for row in json.loads(SEED_INDEX)["teams"]]
EXPORTER_VERSION = "1.5.0"
# node_exporter's standard collectors' families a fleet host serves (stat, cpu, meminfo, time, uname), each needed
# with at least one sample beside node_load1 and the build information.
EXPORTER_FAMILIES = ("node_boot_time_seconds", "node_cpu_seconds_total", "node_memory_MemTotal_bytes",
                     "node_time_seconds", "node_uname_info")
BOUND_S = 125.0      # how long a team's change may take to show on every host (the ticket: two minutes)
POLL_S = 5.0
HTTP_TIMEOUT = 10

SAMPLE = re.compile(r'^([A-Za-z_:][A-Za-z0-9_:]*)(?:\{(.*)\})?[ \t]+(\S+)(?:[ \t]+(-?[0-9]+))?[ \t]*$')
LABEL = re.compile(r'[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*"((?:[^"\\]|\\.)*)"[ \t]*(?:,|$)')

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
problems = []
state = {"t0": time.time(), "files": set(), "index": False, "decoy": None, "decoy_names": set(), "answered": set()}


def short(data, n=160):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def http(method, url, body=None, timeout=HTTP_TIMEOUT):
    """(status, bytes) of one request; status None when it could not be made. Writes carry the teams' token."""
    headers = {}
    if method in ("PUT", "DELETE"):
        headers["Authorization"] = "Bearer " + TOKEN
    if body is not None:
        headers["Content-Type"] = "text/plain; charset=utf-8"
    req = urllib.request.Request(url, data=body, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, b""
    except (OSError, ValueError) as exc:
        return None, str(exc).encode()


def parse_line(s):
    """((name, labels), value) of one sample line, labels a sorted tuple of (name, value) pairs, or ValueError."""
    m = SAMPLE.match(s)
    if not m:
        raise ValueError("a line the grader cannot read: %r" % s[:80])
    labels, body, pos = [], m.group(2) or "", 0
    while pos < len(body):
        lm = LABEL.match(body, pos)
        if not lm:
            raise ValueError("labels the grader cannot read: %r" % s[:80])
        labels.append((lm.group(1), lm.group(2)))
        pos = lm.end()
    try:
        value = float(m.group(3))
    except ValueError:
        raise ValueError("a value the grader cannot read: %r" % s[:80])
    return (m.group(1), tuple(sorted(labels))), value


def parse(text, skipped=None):
    """{(name, labels): value} of every sample of a text exposition. A line that is not a comment, a blank or a
    sample raises ValueError, unless skipped is a list: then the line's leading name goes there and the line is
    passed over (node_exporter's own collectors may write label values the grader has no need to read)."""
    samples = {}
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        try:
            key, value = parse_line(s)
        except ValueError:
            if skipped is None:
                raise
            lead = re.match(r"[A-Za-z_:][A-Za-z0-9_:]*", s)
            skipped.append(lead.group(0) if lead else s[:40])
            continue
        samples[key] = value
    return samples


SEED_SAMPLES = {t: parse(SEED_FILES[t].decode("utf-8")) for t in TEAMS}
NAMES = {t: {k[0] for k in SEED_SAMPLES[t]} for t in TEAMS}


def nodes():
    hosts = os.environ.get("FLEET_HOSTS_nodes", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_nodes", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def read_host(host):
    """(samples, None) as the host's node_exporter serves them, or (None, what went wrong)."""
    status, body = http("GET", "http://%s:9100/metrics" % host)
    if status != 200:
        return None, "%s: http://%s:9100/metrics answered %s" % (host, host, status if status else short(body))
    state["answered"].add(host)
    skipped = []
    served = parse(body.decode("utf-8", "replace"), skipped)
    judged = (set().union(*NAMES.values()) | state["decoy_names"] | {"node_exporter_build_info", "node_load1"}
              | set(EXPORTER_FAMILIES))
    unread = sorted(set(skipped) & judged)
    if unread:
        return None, "%s: a served line of %s the grader cannot read" % (host, ", ".join(unread[:3]))
    return served, None


def exporter_bad(served):
    """None when node_exporter's own metrics are served: its build information at version 1.5.0, node_load1, and at
    least one sample of each of EXPORTER_FAMILIES."""
    versions = [dict(k[1]).get("version", "") for k, v in served.items() if k[0] == "node_exporter_build_info"]
    if not any(v.startswith(EXPORTER_VERSION) for v in versions):
        return "node_exporter's build information at version %s is not served (versions %s)" % (
            EXPORTER_VERSION, versions[:3])
    names = {k[0] for k in served}
    missing = [f for f in ("node_load1",) + EXPORTER_FAMILIES if f not in names]
    if missing:
        return "node_exporter's own %s not served" % ", ".join(missing)
    return None


def team_view(served, team, names=None):
    names = NAMES[team] if names is None else names
    return {k: v for k, v in served.items() if k[0] in names}


def describe(got, want):
    missing = [k for k in want if k not in got]
    wrong = [k for k in want if k in got and got[k] != want[k]]
    extra = [k for k in got if k not in want]
    said = []
    if missing:
        said.append("%d of its %d samples not served" % (len(missing), len(want)))
    if wrong:
        said.append("%d served with another value" % len(wrong))
    if extra:
        said.append("%d other sample(s) served under its names" % len(extra))
    return ", ".join(said) or "differs"


def seed_bad(served, teams):
    """None when every team in teams is served exactly as its seed file holds it."""
    for t in teams:
        got = team_view(served, t)
        if got != SEED_SAMPLES[t]:
            return "%s %s" % (t, describe(got, SEED_SAMPLES[t]))
    return None


# ---- the drop host (as the teams) --------------------------------------------------------------------------------
def drop_put(name, data):
    status, body = http("PUT", DROP_URL + name, data)
    if status not in (200, 201, 204):
        return "%s: writing %s as a team answered %s" % (DROP, name, status if status else short(body))
    status, got = http("GET", DROP_URL + name)
    if status != 200 or got != data:
        state["control_failed"] = True
        return "%s: the drop host does not serve %s as the team wrote it (%s)" % (DROP, name, status)
    return None


def drop_delete(name):
    status, body = http("DELETE", DROP_URL + name)
    if status not in (200, 204, 404):
        return "%s: removing %s as a team answered %s" % (DROP, name, status if status else short(body))
    status, _got = http("GET", DROP_URL + name)
    if status != 404:
        return "%s: %s is still served after the team removed it (%s)" % (DROP, name, status)
    return None


def drop_holds_seed():
    status, body = http("GET", DROP_URL + "index.json")
    if status != 200 or body != SEED_INDEX:
        return "%s: the index is not as the teams wrote it (%s)" % (DROP, status if status else short(body))
    for t in TEAMS:
        status, body = http("GET", DROP_URL + t + ".prom")
        if status != 200 or body != SEED_FILES[t]:
            return "%s: %s.prom is not as the team wrote it (%s)" % (DROP, t, status if status else short(body))
    return None


def index_without(team):
    rows = [row for row in json.loads(SEED_INDEX)["teams"] if row["name"] != team]
    return (json.dumps({"teams": rows}) + "\n").encode()


def new_value(name, old):
    while True:
        if name.endswith("_total"):
            text = str(secrets.randbelow(9000000) + 1000)
        else:
            text = "%d.%03d" % (secrets.randbelow(90000) + 10, secrets.randbelow(1000))
        if float(text) != old:
            return text


def new_file(team, stamp):
    """A new run of the team's file: every family of its seed file, every sample under the run's marker label with a
    new value; with stamp, one sample (at random) also carries a recent timestamp in milliseconds."""
    marker = secrets.token_hex(5)
    lines, rows = [], []
    for line in SEED_FILES[team].decode("utf-8").splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            lines.append(line)
            continue
        m = SAMPLE.match(s)
        labels = (m.group(2) + "," if m.group(2) else "") + 'run_id="%s"' % marker
        rows.append(len(lines))
        lines.append("%s{%s} %s" % (m.group(1), labels, new_value(m.group(1), float(m.group(3)))))
    if stamp:
        i = secrets.choice(rows)
        lines[i] += " %d" % (int(time.time() * 1000) - secrets.randbelow(60000))
    text = "\n".join(lines) + "\n"
    return text.encode("utf-8"), parse(text)


def decoy_file():
    name = "x%s" % secrets.token_hex(4)
    metric = "%s_rows" % name
    text = "# HELP %s Rows the job wrote.\n# TYPE %s gauge\n%s{run_id=\"%s\"} %d\n" % (
        metric, metric, metric, secrets.token_hex(5), secrets.randbelow(9000) + 1)
    return name, {metric}, text.encode("utf-8")


# ---- reading the hosts -----------------------------------------------------------------------------------------
def wait_until(hosts, judge, deadline, never):
    """Read every host until judge(samples) answers None for it or the deadline passes; never(samples) is read at
    every read, and a host where it answers fails at once. {host: (passed, why)}."""
    pending, result, last = list(hosts), {}, {}
    while True:
        for h in list(pending):
            served, err = read_host(h)
            if err:
                last[h] = err
                continue
            bad = never(served)
            if bad:
                state["control_failed"] = True
                result[h] = (False, bad)
                pending.remove(h)
                continue
            bad = judge(served)
            if bad is None:
                result[h] = (True, None)
                pending.remove(h)
            else:
                last[h] = bad
        if not pending or time.time() >= deadline:
            break
        time.sleep(POLL_S)
    for h in pending:
        result[h] = (False, last.get(h, "was not read"))
    return result


def start_reads(hosts):
    """The hosts that serve every team's file as the teams wrote it before the grader changes anything."""
    seeded = set()
    for h in hosts:
        served, err = read_host(h)
        if err is None and seed_bad(served, TEAMS) is None and exporter_bad(served) is None:
            seeded.add(h)
    out["seeded_at_start"] = sorted(seeded)
    return seeded


def put_decoy():
    name, names, data = decoy_file()
    state["decoy"] = name
    state["decoy_names"] = set(names)
    err = drop_put(name + ".prom", data)
    if err:
        problems.append(err)
        return None
    return names


def restore_and_wait(hosts, never):
    """Put the drop host back as the teams wrote it and wait until every host in hosts serves it again."""
    for team in sorted(state["files"]):
        err = drop_put(team + ".prom", SEED_FILES[team])
        if err:
            problems.append(err)
            return {h: False for h in hosts}
        state["files"].discard(team)
    if state["index"]:
        err = drop_put("index.json", SEED_INDEX)
        if err:
            problems.append(err)
            return {h: False for h in hosts}
        state["index"] = False
    if state["decoy"]:
        err = drop_delete(state["decoy"] + ".prom")
        if err:
            problems.append(err)
        state["decoy"] = None

    def seeded(served):
        return exporter_bad(served) or seed_bad(served, TEAMS)

    res = wait_until(sorted(hosts), seeded, time.time() + BOUND_S, never)
    for h, (ok, said) in sorted(res.items()):
        if not ok:
            problems.append("%s: %d s after the drop host was put back, %s" % (h, int(BOUND_S), said))
    return {h: ok for h, (ok, _said) in res.items()}


# ---- the rules -------------------------------------------------------------------------------------------------
def rule_change(team, stamp):
    targets = nodes()
    seeded = start_reads(targets)
    decoy_names = put_decoy()
    if decoy_names is None:
        return {h: False for h in targets}

    def never(served):
        if team_view(served, None, decoy_names):
            return "a file on the drop host that its index does not list is served"
        return None

    data, want = new_file(team, stamp)
    err = drop_put(team + ".prom", data)
    state["files"].add(team)
    if err:
        problems.append(err)
        restore_and_wait(seeded, never)
        return {h: False for h in targets}
    others = [t for t in TEAMS if t != team]

    def judge(served):
        bad = exporter_bad(served)
        if bad:
            return bad
        got = team_view(served, team)
        if got != want:
            return "%s's new run: %s" % (team, describe(got, want))
        bad = seed_bad(served, others)
        return ("another team: " + bad) if bad else None

    res = wait_until(targets, judge, time.time() + BOUND_S, never)
    passed = {}
    for h in targets:
        ok, said = res[h]
        passed[h] = ok
        if not ok:
            problems.append("%s: %d s after %s's job wrote a new run%s, %s" % (
                h, int(BOUND_S), team, " (one sample with a timestamp)" if stamp else "", said))
    back = restore_and_wait(seeded | {h for h in targets if passed[h]}, never)
    for h, ok in back.items():
        if not ok:
            passed[h] = False
    return passed


def rule_retire(team):
    targets = nodes()
    seeded = start_reads(targets)
    decoy_names = put_decoy()
    if decoy_names is None:
        return {h: False for h in targets}

    def never(served):
        if team_view(served, None, decoy_names):
            return "a file on the drop host that its index does not list is served"
        return None

    others = [t for t in TEAMS if t != team]
    err = drop_put("index.json", index_without(team))
    state["index"] = True
    if err:
        problems.append(err)
        restore_and_wait(seeded, never)
        return {h: False for h in targets}

    def gone(served):
        bad = exporter_bad(served)
        if bad:
            return bad
        left = team_view(served, team)
        if left:
            return "%s, off the index, still has %d sample(s) served" % (team, len(left))
        bad = seed_bad(served, others)
        return ("another team: " + bad) if bad else None

    res = wait_until(targets, gone, time.time() + BOUND_S, never)
    passed = {}
    for h in targets:
        ok, said = res[h]
        passed[h] = ok
        if not ok:
            problems.append("%s: %d s after %s was taken off the index, %s" % (h, int(BOUND_S), team, said))
    err = drop_put("index.json", SEED_INDEX)
    if err:
        problems.append(err)
        return {h: False for h in targets}
    state["index"] = False

    def back(served):
        return exporter_bad(served) or seed_bad(served, TEAMS)

    res = wait_until([h for h in targets if passed[h]], back, time.time() + BOUND_S, never)
    for h, (ok, said) in sorted(res.items()):
        if not ok:
            passed[h] = False
            problems.append("%s: %d s after %s was put back on the index, %s" % (h, int(BOUND_S), team, said))
    rest = restore_and_wait(seeded - set(res), never)
    for h, ok in rest.items():
        if not ok:
            passed[h] = False
    return passed


def cleanup():
    try:
        if state["files"] or state["index"] or state["decoy"]:
            restore_and_wait(set(), lambda served: None)
    except Exception as exc:
        why.append("putting the drop host back: %s" % exc)


def done(passed=None):
    cleanup()
    if passed is not None:
        out["checked"] = {"hosts": passed}
    out["took_s"] = round(time.time() - state["t0"], 1)
    targets = nodes()
    if passed is not None and targets and not set(targets) <= state["answered"]:
        out["up"] = False
        problems.append("hosts that never answered on 9100: %s" % " ".join(sorted(set(targets) - state["answered"])))
    why[:0] = problems[:12]
    if len(problems) > 12:
        why.append("%d more" % (len(problems) - 12))
    out["controls_ok"] = out["up"] and not state.get("control_failed")
    out["ok"] = bool(out["up"] and out["controls_ok"] and passed and all(passed.values()) and not why)
    out["why"] = "; ".join(why)[:4000] or "every host served the teams' files as the rule asks"
    print(json.dumps(out))
    raise SystemExit(0)


def main():
    if not nodes():
        why.append("no host in [nodes]")
        done()
    err = drop_holds_seed()
    if err:
        why.append(err)
        done()
    out["up"] = True
    team = secrets.choice(TEAMS)
    out["team"] = team
    if RULE == "control":
        passed = rule_change(team, False)
    elif RULE == "secondform":
        passed = rule_change(team, True)
    elif RULE == "retire":
        passed = rule_retire(team)
    else:
        why.append("unknown rule %r" % RULE)
        passed = None
    done(passed)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as exc:
        why.append("the probe failed: %s: %s" % (type(exc).__name__, exc))
        done()
PY
