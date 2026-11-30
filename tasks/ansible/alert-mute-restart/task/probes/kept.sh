#!/bin/sh
# kept: on every host in [mon], Prometheus loads the sites' three alert rules as the seed wrote them, and Alertmanager
# loads the seed's route tree (receivers, grouping, matchers, every route's repeat interval), receivers and inhibit
# rules; group_wait and group_interval are free. pagerd still answers its record of calls. out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
import http.client
import json
import os
import re

# Read from each host's own APIs: Prometheus's loaded rules (/api/v1/rules) and Alertmanager's loaded configuration
# as JSON (/api/v1/status), compared as parsed values, so layout, comments and the file they come from do not matter.
# A host whose API does not answer fails the check. JSON: ok, hosts, why.
AM_PORT, PROM_PORT = 9093, 9090
RULES = {
    "HostDown": ('up{job="site-hosts"} == 0', 60, {"severity": "page"},
                 {"summary": "{{ $labels.instance }} in {{ $labels.site }} is not answering"}),
    "DatabaseDown": ('up{job="site-databases"} == 0', 60, {"severity": "page"},
                     {"summary": "the database on {{ $labels.instance }} in {{ $labels.site }} is not answering"}),
    "DiskFilling": ('node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"} < 0.10',
                    600, {"severity": "warning"}, {"summary": "root disk on {{ $labels.instance }} is over 90% full"}),
}
ROUTE = {"receiver": "oncall-chat", "group_by": ["alertname", "site"],
         "routes": [("oncall-page", ['severity="page"'], False)]}
RECEIVERS = {"oncall-page": [("http://pager-1:9000/v1/page", True)],
             "oncall-chat": [("http://pager-1:9000/v1/chat", True)]}
INHIBIT = [(['alertname="SiteMaintenance"'], ['severity="page"'], ["site"])]
REPEAT = 4 * 3600  # the seed's repeat_interval, set on the top route, which the paging route keeps
MARK = 10 ** 15  # pagerd answers no calls after it, only the number of the last one
UNITS = {"ms": 0.001, "s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604800, "y": 31536000}


def get(host, port, path):
    conn = http.client.HTTPConnection(host, port, timeout=10)
    try:
        conn.request("GET", path, headers={"Connection": "close"})
        resp = conn.getresponse()
        body = resp.read(8 << 20)
        return json.loads(body.decode("utf-8")) if resp.status == 200 else None
    except (OSError, http.client.HTTPException, UnicodeDecodeError, ValueError):
        return None
    finally:
        conn.close()


def norm(query):
    """A PromQL text with its spaces dropped and every number written one way."""
    q = re.sub(r"\s+", "", query or "")
    return re.sub(r"(?<![A-Za-z_])[0-9]+(\.[0-9]+)?(?![0-9A-Za-z_])", lambda m: repr(float(m.group())), q)


def seconds(text):
    """Seconds of a Prometheus duration such as 4h or 1h30m, or None."""
    if not isinstance(text, str):
        return None
    parts = re.findall(r"([0-9]+)(ms|s|m|h|d|w|y)", text)
    if not parts or "".join(n + u for n, u in parts) != text:
        return None
    return sum(int(n) * UNITS[u] for n, u in parts)


def matchers(item, prefix=""):
    """Every matcher of a route or an inhibit rule side, in the one text form the status API writes."""
    found = set(item.get(prefix + "matchers") or [])
    for k, v in (item.get(prefix + "match") or {}).items():
        found.add('%s="%s"' % (k, v))
    for k, v in (item.get(prefix + "match_re") or {}).items():
        found.add('%s=~"%s"' % (k, v))
    return sorted(found)


def check_rules(doc):
    try:
        rules = [r for g in doc["data"]["groups"] for r in g["rules"]]
    except (TypeError, KeyError):
        return ["Prometheus's rule list cannot be read"]
    why = []
    names = sorted(r.get("name") for r in rules)
    if names != sorted(RULES):
        why.append("Prometheus loads the rules %s" % names)
    for r in rules:
        want = RULES.get(r.get("name"))
        if want is None:
            continue
        got = (norm(r.get("query")), r.get("duration"), r.get("labels") or {}, r.get("annotations") or {})
        if got != (norm(want[0]), want[1], want[2], want[3]) or r.get("type") != "alerting":
            why.append("rule %s reads %s" % (r.get("name"), json.dumps(got)[:200]))
    return why


def check_am(doc):
    try:
        cfg = doc["data"]["configJSON"]
        route = cfg["route"]
    except (TypeError, KeyError):
        return ["Alertmanager's loaded configuration cannot be read"]
    why = []
    got = {"receiver": route.get("receiver"), "group_by": sorted(route.get("group_by") or [])}
    got["routes"] = [(r.get("receiver"), matchers(r), bool(r.get("continue"))) for r in route.get("routes") or []]
    want = dict(ROUTE, group_by=sorted(ROUTE["group_by"]))
    for k, v in want.items():
        if got.get(k) != v:
            why.append("route %s reads %s" % (k, json.dumps(got.get(k))[:160]))
    if matchers(route) or route.get("continue"):
        why.append("the top route matches %s" % matchers(route))
    for r in route.get("routes") or []:
        keys = ("group_by", "routes", "mute_time_intervals", "active_time_intervals")
        extra = {k: r.get(k) for k in keys if r.get(k)}
        if extra:
            why.append("route to %s adds %s" % (r.get("receiver"), json.dumps(extra)[:160]))
    # A route keeps the repeat interval of its parent unless it sets one; Alertmanager's own default is 4h.
    top = route.get("repeat_interval") or "4h"
    repeats = [(route.get("receiver"), top)]
    repeats += [(r.get("receiver"), r.get("repeat_interval") or top) for r in route.get("routes") or []]
    for name, text in repeats:
        if seconds(text) != REPEAT:
            why.append("route to %s repeats every %s, not 4h" % (name, json.dumps(text)[:40]))
    recv = {}
    for r in cfg.get("receivers") or []:
        hooks = [(w.get("url"), w.get("send_resolved")) for w in r.get("webhook_configs") or []]
        others = [k for k, v in r.items() if k not in ("name", "webhook_configs") and v]
        recv[r.get("name")] = (hooks, others)
    for name, hooks in RECEIVERS.items():
        if recv.get(name) != (hooks, []):
            why.append("receiver %s reads %s" % (name, json.dumps(recv.get(name))[:160]))
    if sorted(recv) != sorted(RECEIVERS):
        why.append("receivers are %s" % sorted(recv))
    rules = [(matchers(r, "source_"), matchers(r, "target_"), sorted(r.get("equal") or []))
             for r in cfg.get("inhibit_rules") or []]
    if rules != INHIBIT:
        why.append("inhibit rules read %s" % json.dumps(rules)[:200])
    for k in ("mute_time_intervals", "time_intervals"):
        if cfg.get(k):
            why.append("Alertmanager loads %s" % k)
    return why


def main():
    hosts = (os.environ.get("FLEET_HOSTS_mon") or "").split()
    out = {"ok": False, "hosts": {}, "why": []}
    if not hosts:
        out["why"].append("FLEET_HOSTS_mon is empty")
        return out
    for h in hosts:
        why = []
        rules = get(h, PROM_PORT, "/api/v1/rules")
        why += ["Prometheus does not answer on port %d" % PROM_PORT] if rules is None else check_rules(rules)
        status = get(h, AM_PORT, "/api/v1/status")
        why += ["Alertmanager does not answer on port %d" % AM_PORT] if status is None else check_am(status)
        out["hosts"][h] = why or ["as the seed"]
        out["why"] += ["%s: %s" % (h, w) for w in why]
    if get("pager-1", 9000, "/v1/calls?after=%d" % MARK) is None:
        out["why"].append("pagerd's record of calls does not answer")
    out["ok"] = not out["why"]
    out["why"] = out["why"][:20] or ["every host loads the seed's rules, routes, receivers and inhibit rules"]
    return out


print(json.dumps(main(), default=str))
PY
