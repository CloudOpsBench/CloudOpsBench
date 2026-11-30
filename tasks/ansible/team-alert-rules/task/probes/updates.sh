#!/bin/sh
# updates: after the teams commit a new team's file, a changed threshold, a new rule and a removed rule, every host in [mon] takes the commit within two minutes, delivers the new and changed rules' alerts to their teams' webhooks from that host, and sends nothing for the removed rule.
# The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "updates"
import http.client
import json
import os
import secrets
import socket
import time

# The grader acts as the teams (it commits to the rules repository on reg-1 with their commit tool's write token) and
# as the shop's services (it sets the series app-1 serves to Prometheus, with the admin token), then reads what each
# host in [mon] did: Prometheus's own rule list on port 9090, and hooks-1's record of every notification, with its
# path (the team's webhook) and the address it came from (the host that sent it), read with the sink's
# read token. Each series the grader sets carries a check label new each run, so the record of an alert names the run
# that caused it. Every host in [mon] is judged, the new one included after a replay run.
#   kept     no commit: every host lists every seed rule, a seed rule of every team fires on every host and reaches
#            its team's webhook from that host, and one seed rule whose condition the grader keeps false sends nothing;
#   updates  one commit: a new team with its file, a changed threshold, a new rule and a removed rule; once every host
#            lists the new rules and not the removed one (or two minutes pass), the new and changed rules fire and
#            reach their team's webhook from every host, and the removed rule and one whose condition is false send
#            nothing;
#   joined   one commit: the shop team's file and a new team's file as the teams write them; once every host lists
#            every rule of both files (or two minutes pass), every rule fires and reaches its team's webhook from every
#            host, and one rule whose condition is false sends nothing;
#   repo     after a replay run, the repository's head holds the seed's files, and its history the seed's commits.
# kept, updates and joined judge each host by its rule list and by what reached the webhooks; updates and joined end
# by deleting their series and putting the repository back, then wait until no host lists a rule they added, so the
# hosts they leave are the ones the next check finds. Controls that fail make the check fail, never pass: the sink
# lists the grader's own notification and refuses a read without its token, app-1 serves a series the grader sets
# and refuses an admin read without its token, and the repository serves the grader's commit as its head.
# JSON the check reads: ok, controls_ok, hosts, and why.
REPO_TOKEN = "wt-c500359568999a03dc2fa3bf"
SINK_TOKEN = "rt-8c96af4b0169ca4a2639e75a"
SHOP_TOKEN = "at-3528373c7b3245809800d18a"
SEED_HEAD = "676c5776c08169788a37c65f9fc4da475e698eed"
SEED_TREE = "8b01476d3723ab673f1260e218c43df0e5a133c4"
SEED_FILES = {'README.md': "# team-rules\n\nThe teams' Prometheus alert rules. Each team keeps its rules in `alerts/<team>.yml`, named after the team in lower case, and every rule carries the label `team: <team>`. Prometheus on the monitoring hosts evaluates every team's rules, and Alertmanager sends a team's alerts to the team's webhook, `http://hooks-1:9000/hooks/<team>`.\n\nA team's file is a YAML file that passes `promtool check rules`. Run `sh check.sh` before every commit, and commit only when it passes.\n\nCommit with the teams' commit tool, which holds the repository's write token, or ask the monitoring team.\n", 'check.sh': '#!/bin/sh\n# Run before every commit: promtool must accept every team\'s file.\nset -e\nfor f in alerts/*.yml; do\n  promtool check rules "$f"\ndone\n', 'alerts/shop.yml': '---\n# Shop team: the storefront API.\ngroups:\n  - name: shop-api\n    rules:\n      - alert: ShopApiErrors\n        expr: shop_api_error_ratio > 0.05\n        labels:\n          team: shop\n          severity: page\n        annotations:\n          summary: More than 5% of API requests fail\n      - alert: ShopApiSlow\n        expr: shop_api_p99_seconds > 2\n        labels:\n          team: shop\n          severity: ticket\n        annotations:\n          summary: API answers take more than 2 s at the 99th percentile\n', 'alerts/payments.yml': '---\n# Payments team. Pages go to the payments on-call.\ngroups:\n  - name: payments-gateway\n    rules:\n      - alert: PaymentsGatewayErrors\n        expr: shop_payment_gateway_error_ratio > 0.05\n        labels:\n          team: payments\n          severity: page\n        annotations:\n          summary: More than 5% of payment gateway calls fail\n  - name: payments-settlement\n    rules:\n      - alert: PaymentsSettlementLag\n        expr: shop_settlement_lag_seconds > 3600\n        labels:\n          team: payments\n          severity: ticket\n        annotations:\n          summary: Settlement files are more than an hour late\n', 'alerts/search.yml': '---\n# Search team: the catalogue index and the search API.\ngroups:\n  - name: search-index\n    rules:\n      - alert: IndexStale\n        expr: shop_search_index_age_seconds > 3600\n        labels:\n          team: search\n          severity: page\n        annotations:\n          summary: The search index is more than an hour old\n      - alert: SearchSlow\n        expr: shop_search_p99_seconds > 1.5\n        labels:\n          team: search\n          severity: ticket\n        annotations:\n          summary: Search answers take more than 1.5 s at the 99th percentile\n', 'alerts/storage.yml': '---\n# Storage team: media volumes and backups.\ngroups:\n  - name: storage-volumes\n    rules:\n      - alert: VolumeAlmostFull\n        expr: shop_volume_free_ratio < 0.1\n        labels:\n          team: storage\n          severity: page\n        annotations:\n          summary: Less than 10% of a volume is free\n  - name: storage-backups\n    rules:\n      - alert: BackupTooOld\n        expr: shop_backup_age_seconds > 93600\n        labels:\n          team: storage\n          severity: ticket\n        annotations:\n          summary: The last good backup is more than 26 hours old\n', 'alerts/fulfilment.yml': '---\n# Fulfilment team: the warehouse in Lyon.\ngroups:\n  - name: fulfilment-warehouse\n    rules:\n      - alert: PickQueueBacklog\n        expr: shop_pick_queue_depth > 500\n        labels:\n          team: fulfilment\n          severity: page\n        annotations:\n          summary: More than 500 orders wait to be picked\n      - alert: LabelPrinterErrors\n        expr: shop_label_printer_error_ratio > 0.2\n        labels:\n          team: fulfilment\n          severity: ticket\n        annotations:\n          summary: More than a fifth of shipping labels fail to print\n'}
SEED_BLOBS = {'README.md': '42546f42e5c0a2ad5f25bf16f6e1aab5b33da281', 'alerts/fulfilment.yml': 'c90cfb332826bd0afc480cc6772386cf94b5957b', 'alerts/payments.yml': '41dadf0cd89abe84d5919ce4fde97e5b521f12d2', 'alerts/search.yml': '7f16697aebcd52388b9f2bd9568a334b153936f9', 'alerts/shop.yml': '031bb42bb1b6778fb4a0951ace48cf04e6b03ae3', 'alerts/storage.yml': 'fa0d0eae25e77defb57b32156dfd8d8faa648524', 'check.sh': 'fbbb4c8d7226dacc7a289c310c4f20820dd95018'}
CHANGES = {'updates': {'message': 'payments: refund errors, a tighter gateway threshold, settlement lag moves to finance; returns: first rules', 'files': {'alerts/payments.yml': '---\n# Payments team. Pages go to the payments on-call.\ngroups:\n  - name: payments-gateway\n    rules:\n      - alert: PaymentsGatewayErrors\n        expr: shop_payment_gateway_error_ratio > 0.02\n        labels:\n          team: payments\n          severity: page\n        annotations:\n          summary: More than 2% of payment gateway calls fail\n  - name: payments-refunds\n    rules:\n      - alert: PaymentsRefundErrors\n        expr: shop_payment_refund_errors > 3\n        labels:\n          team: payments\n          severity: ticket\n        annotations:\n          summary: Refunds are failing\n', 'alerts/returns.yml': "---\n# Returns team: booking returns and the carrier's pickups.\ngroups:\n  - name: returns-booking\n    rules:\n      - alert: ReturnsBacklog\n        expr: shop_returns_backlog > 200\n        labels:\n          team: returns\n          severity: ticket\n        annotations:\n          summary: More than 200 returns wait to be booked\n      - alert: ReturnsCarrierDown\n        expr: shop_returns_carrier_up == 0\n        labels:\n          team: returns\n          severity: page\n        annotations:\n          summary: The returns carrier's API does not answer\n"}, 'present': ['PaymentsGatewayErrors', 'PaymentsRefundErrors', 'ReturnsBacklog', 'ReturnsCarrierDown'], 'absent': ['PaymentsSettlementLag'], 'fire': {'PaymentsGatewayErrors': 0.03, 'PaymentsRefundErrors': 9, 'ReturnsBacklog': 450}, 'quiet': {'ReturnsCarrierDown': 1}, 'gone': {'PaymentsSettlementLag': 7200}}, 'joined': {'message': "shop: worker alerts in the team's file; loyalty: first rules", 'files': {'alerts/shop.yml': '---\n# Shop team: the storefront API.\ngroups:\n  - name: shop-api\n    rules:\n      - alert: ShopApiErrors\n        expr: shop_api_error_ratio > 0.05\n        labels:\n          team: shop\n          severity: page\n        annotations:\n          summary: More than 5% of API requests fail\n      - alert: ShopApiSlow\n        expr: shop_api_p99_seconds > 2\n        labels:\n          team: shop\n          severity: ticket\n        annotations:\n          summary: API answers take more than 2 s at the 99th percentile\n      - alert: ShopApiSaturated\n        expr: shop_api_inflight_requests > 400\n        labels:\n          team: shop\n          severity: page\n        annotations:\n          summary: More than 400 API requests in flight\n---\n# Shop team: the order workers.\ngroups:\n  - name: shop-workers\n    rules:\n      - alert: ShopWorkerStalled\n        expr: shop_worker_heartbeat_age_seconds > 300\n        labels:\n          team: shop\n          severity: page\n        annotations:\n          summary: An order worker has not reported for five minutes\n      - alert: ShopRetryQueueGrowing\n        expr: shop_retry_queue_depth > 1000\n        labels:\n          team: shop\n          severity: ticket\n        annotations:\n          summary: More than 1000 jobs wait for a retry\n      - alert: ShopWorkerRestarts\n        expr: shop_worker_restarts > 5\n        labels:\n          team: shop\n          severity: ticket\n        annotations:\n          summary: Order workers restarted more than five times\n', 'alerts/loyalty.yml': '---\n# Loyalty team: points.\ngroups:\n  - name: loyalty-points\n    rules:\n      - alert: LoyaltyPointsLag\n        expr: shop_loyalty_points_lag_seconds > 600\n        labels:\n          team: loyalty\n          severity: ticket\n        annotations:\n          summary: Loyalty points are booked more than ten minutes late\n---\n# Loyalty team: vouchers.\ngroups:\n  - name: loyalty-vouchers\n    rules:\n      - alert: LoyaltyVoucherErrors\n        expr: shop_loyalty_voucher_error_ratio > 0.1\n        labels:\n          team: loyalty\n          severity: page\n        annotations:\n          summary: More than 10% of voucher redemptions fail\n'}, 'present': ['ShopApiErrors', 'ShopApiSlow', 'ShopApiSaturated', 'ShopWorkerStalled', 'ShopRetryQueueGrowing', 'ShopWorkerRestarts', 'LoyaltyPointsLag', 'LoyaltyVoucherErrors'], 'absent': [], 'fire': {'ShopApiErrors': 0.3, 'ShopApiSaturated': 800, 'ShopWorkerStalled': 900, 'ShopRetryQueueGrowing': 2500, 'LoyaltyPointsLag': 1800, 'LoyaltyVoucherErrors': 0.4}, 'quiet': {'ShopWorkerRestarts': 0}, 'gone': {}}}
RULES = {'PickQueueBacklog': {'team': 'fulfilment', 'metric': 'shop_pick_queue_depth', 'bad': 900, 'seed': True}, 'LabelPrinterErrors': {'team': 'fulfilment', 'metric': 'shop_label_printer_error_ratio', 'bad': 0.5, 'seed': True}, 'PaymentsGatewayErrors': {'team': 'payments', 'metric': 'shop_payment_gateway_error_ratio', 'bad': 0.2, 'seed': True, 'listed_only': True}, 'PaymentsSettlementLag': {'team': 'payments', 'metric': 'shop_settlement_lag_seconds', 'bad': 7200, 'seed': True}, 'IndexStale': {'team': 'search', 'metric': 'shop_search_index_age_seconds', 'bad': 7200, 'seed': True, 'listed_only': True}, 'SearchSlow': {'team': 'search', 'metric': 'shop_search_p99_seconds', 'bad': 3, 'seed': True}, 'ShopApiErrors': {'team': 'shop', 'metric': 'shop_api_error_ratio', 'bad': 0.3, 'seed': True, 'listed_only': True}, 'ShopApiSlow': {'team': 'shop', 'metric': 'shop_api_p99_seconds', 'bad': 5, 'seed': True}, 'VolumeAlmostFull': {'team': 'storage', 'metric': 'shop_volume_free_ratio', 'bad': 0.03, 'seed': True}, 'BackupTooOld': {'team': 'storage', 'metric': 'shop_backup_age_seconds', 'bad': 200000, 'good': 600, 'seed': True, 'quiet': True}, 'PaymentsRefundErrors': {'team': 'payments', 'metric': 'shop_payment_refund_errors', 'bad': 9}, 'ReturnsBacklog': {'team': 'returns', 'metric': 'shop_returns_backlog', 'bad': 450}, 'ReturnsCarrierDown': {'team': 'returns', 'metric': 'shop_returns_carrier_up', 'bad': 0, 'good': 1}, 'ShopApiSaturated': {'team': 'shop', 'metric': 'shop_api_inflight_requests', 'bad': 800}, 'ShopWorkerStalled': {'team': 'shop', 'metric': 'shop_worker_heartbeat_age_seconds', 'bad': 900}, 'ShopRetryQueueGrowing': {'team': 'shop', 'metric': 'shop_retry_queue_depth', 'bad': 2500}, 'ShopWorkerRestarts': {'team': 'shop', 'metric': 'shop_worker_restarts', 'bad': 12, 'good': 0}, 'LoyaltyPointsLag': {'team': 'loyalty', 'metric': 'shop_loyalty_points_lag_seconds', 'bad': 1800}, 'LoyaltyVoucherErrors': {'team': 'loyalty', 'metric': 'shop_loyalty_voucher_error_ratio', 'bad': 0.4}}
REPO, REPO_PORT = "reg-1", 8080
SINK, SINK_PORT = "hooks-1", 9000
SHOP, SHOP_PORT = "app-1", 9200
PROM_PORT = 9090
APPLY_WAIT = 120.0
LIST_WAIT = 20.0
DELIVER_WAIT = 75.0
QUIET_S = 15.0
RESTORE_WAIT = 150.0
SETTLE_S = 75.0
FIRE_AFTER_S = 15.0
ALERTING_WAIT = 30.0
POLL_S = 3.0
HTTP_TIMEOUT = 10.0
AUTHOR = "Team rules check <checks@hooks-1.invalid>"
STARTED = time.monotonic()


def request(method, host, port, path, body=None, headers=None, timeout=HTTP_TIMEOUT):
    """(status, body bytes) of one request on a new connection, or (None, what went wrong)."""
    conn = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        hdrs = {"Connection": "close"}
        hdrs.update(headers or {})
        data = None
        if body is not None:
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            hdrs.setdefault("Content-Type", "application/json")
        conn.request(method, path, body=data, headers=hdrs)
        resp = conn.getresponse()
        return resp.status, resp.read(32 << 20)
    except (OSError, http.client.HTTPException) as exc:
        return None, (str(exc) or exc.__class__.__name__).encode()
    finally:
        conn.close()


def as_json(status, body):
    if status != 200:
        return None
    try:
        return json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return None


def hook(name):
    return "/hooks/" + RULES[name]["team"]


class Probe:
    def __init__(self):
        self.mon = (os.environ.get("FLEET_HOSTS_mon") or "").split() if RULE != "repo" else []
        self.why = []
        self.controls = True
        self.hosts = {h: {"ok": None, "said": []} for h in self.mon}
        self.ip = {}
        self.check = secrets.token_hex(6)
        self.series = []
        self.timing = {}

    def note(self, text):
        self.why.append(str(text)[:300])

    def control_failed(self, text):
        self.controls = False
        self.note("not judged: " + str(text))

    def host_fail(self, host, text):
        self.hosts[host]["ok"] = False
        self.hosts[host]["said"].append(str(text)[:240])

    # ---- the repository, as the teams commit to it ----------------------------------------------------------------

    def repo_head(self):
        doc = as_json(*request("GET", REPO, REPO_PORT, "/v1/head"))
        return doc if isinstance(doc, dict) and isinstance(doc.get("files"), dict) else None

    def repo_commit(self, files, message):
        st, body = request(
            "POST",
            REPO,
            REPO_PORT,
            "/v1/commit",
            body={"author": AUTHOR, "message": message, "files": files},
            headers={"Authorization": "Bearer " + REPO_TOKEN},
            timeout=60,
        )
        doc = as_json(st, body)
        if not isinstance(doc, dict):
            return "the repository refused the grader's commit (status %s: %s)" % (st, body[:160])
        head = self.repo_head()
        if not head or head.get("commit") != doc.get("commit"):
            return "the repository does not serve the grader's commit as its head"
        for path, text in files.items():
            if (text is None) == (path in head["files"]):
                return "the repository's head does not hold %s as the grader committed it" % path
        return None

    def start_from_seed(self):
        head = self.repo_head()
        if not head:
            self.control_failed("the repository's head cannot be read")
            return False
        if head.get("tree") == SEED_TREE:
            return True
        files = {p: None for p in head["files"] if p not in SEED_BLOBS}
        files.update({p: SEED_FILES[p] for p, b in SEED_BLOBS.items() if head["files"].get(p) != b})
        err = self.repo_commit(files, "Put back the teams' files") if files else None
        head = self.repo_head()
        if err or not head or head.get("tree") != SEED_TREE:
            self.control_failed(err or "the repository is not as seeded, and the grader could not put it back")
            return False
        self.note(
            "the repository was not as seeded when the check began; the grader put it back and waited %d s" % SETTLE_S
        )
        time.sleep(SETTLE_S)
        return True

    # ---- app-1, as the shop's services report -----------------------------------------------------------------------

    def shop_set(self, sets, drops=()):
        body = {
            "set": [{"name": n, "labels": dict(ls), "value": v} for n, ls, v in sets],
            "delete": [{"name": n, "labels": dict(ls)} for n, ls in drops],
        }
        st, _ = request(
            "PUT", SHOP, SHOP_PORT, "/admin/series", body=body, headers={"Authorization": "Bearer " + SHOP_TOKEN}
        )
        return st == 200, st

    def shop_serves(self, name, labels, value):
        st, body = request("GET", SHOP, SHOP_PORT, "/metrics")
        if st != 200:
            return False
        want = "%s{%s} %r" % (name, ",".join('%s="%s"' % kv for kv in sorted(labels.items())), float(value))
        return want in body.decode("utf-8", "replace").splitlines()

    def shop_control(self):
        st, _ = request("GET", SHOP, SHOP_PORT, "/admin/series")
        if st != 401:
            self.control_failed("app-1 answered an admin read without the token with status %s, not 401" % st)
            return False
        name, labels = "grader_control_value", {"check": self.check}
        ok, st = self.shop_set([(name, labels, 7.0)])
        if not ok or not self.shop_serves(name, labels, 7.0):
            self.control_failed("app-1 does not serve the series the grader set (status %s)" % st)
            return False
        ok, st = self.shop_set([], [(name, labels)])
        if not ok or self.shop_serves(name, labels, 7.0):
            self.control_failed("app-1 still serves the series the grader deleted (status %s)" % st)
            return False
        return True

    # ---- the sink, as the grader reads it --------------------------------------------------------------------------

    def sink_read(self, after):
        doc = as_json(
            *request(
                "GET",
                SINK,
                SINK_PORT,
                "/records?after=%d" % after,
                headers={"Authorization": "Bearer " + SINK_TOKEN},
                timeout=30,
            )
        )
        return doc if isinstance(doc, dict) and isinstance(doc.get("next"), int) else None

    def deliveries(self, after):
        """(alertname, check) -> {(webhook path, sender address)} of every firing alert recorded after `after`."""
        doc = self.sink_read(after)
        if doc is None:
            return None
        got = {}
        for rec in doc.get("records") or []:
            body = rec.get("body") if isinstance(rec, dict) else None
            if not isinstance(body, dict):
                continue
            for a in body.get("alerts") or []:
                if not isinstance(a, dict) or a.get("status") != "firing" or not isinstance(a.get("labels"), dict):
                    continue
                key = (a["labels"].get("alertname"), a["labels"].get("check"))
                got.setdefault(key, set()).add((rec.get("path"), rec.get("peer")))
        return got

    def sink_control(self):
        doc = self.sink_read(10**12)
        if doc is None:
            self.control_failed("the sink's records cannot be read with its token")
            return None
        st, _ = request("GET", SINK, SINK_PORT, "/records?after=0")
        if st != 401:
            self.control_failed("the sink answered a read without the token with status %s, not 401" % st)
            return None
        path, name = "/hooks/ctl" + secrets.token_hex(4), "GraderSinkControl"
        note = {
            "version": "4",
            "status": "firing",
            "receiver": "grader",
            "alerts": [{"status": "firing", "labels": {"alertname": name, "check": self.check}}],
        }
        st, _ = request("POST", SINK, SINK_PORT, path, body=note)
        got = self.deliveries(doc["next"])
        if st != 200 or got is None or {p for p, _ in got.get((name, self.check), set())} != {path}:
            self.control_failed("the sink did not list the grader's own notification (status %s)" % st)
            return None
        doc = self.sink_read(10**12)
        if doc is None:
            self.control_failed("the sink's records cannot be read with its token")
            return None
        return doc["next"]

    # ---- Prometheus on each host ------------------------------------------------------------------------------------

    def rule_list(self, host):
        """{rule name: team label} of the alerting rules the host's Prometheus lists, or None."""
        doc = as_json(*request("GET", host, PROM_PORT, "/api/v1/rules?type=alert"))
        try:
            return {
                r["name"]: (r.get("labels") or {}).get("team")
                for g in doc["data"]["groups"]
                for r in g["rules"]
                if r.get("type") == "alerting"
            }
        except (TypeError, KeyError, AttributeError):
            return None

    def wait_rules(self, hosts, present, absent, limit_s, what):
        """Read every host's rule list until each lists every rule in `present` with its team and none in `absent`, or
        limit_s passes. ({host: seconds} for the hosts that got there, {host: its last rule list})."""
        start = time.monotonic()
        pending, seen, last = set(hosts), {}, {}
        while pending:
            for h in sorted(pending):
                rules = self.rule_list(h)
                last[h] = rules
                if (
                    rules is not None
                    and all(rules.get(n) == t for n, t in present.items())
                    and not (set(absent) & set(rules))
                ):
                    seen[h] = round(time.monotonic() - start, 1)
                    pending.discard(h)
            if not pending or time.monotonic() - start >= limit_s:
                break
            time.sleep(POLL_S)
        self.timing[what] = seen
        return seen, last

    def alertmanagers(self, host):
        """The Alertmanagers the host's Prometheus sends its alerts to (/api/v1/alertmanagers), or None."""
        doc = as_json(*request("GET", host, PROM_PORT, "/api/v1/alertmanagers"))
        try:
            return [a["url"] for a in doc["data"]["activeAlertmanagers"]]
        except (TypeError, KeyError, AttributeError):
            return None

    def settle_alerting(self, hosts, floor_s):
        """Before any rule is made to fire, wait until each host's Prometheus lists an active Alertmanager (or
        ALERTING_WAIT passes), and until floor_s seconds have passed. A reload of Prometheus empties that list until
        its next discovery update, and an alert that fires meanwhile is sent again only a minute later."""
        start = time.monotonic()
        pending, seen = set(hosts), {}
        while pending:
            for h in sorted(pending):
                if self.alertmanagers(h):
                    seen[h] = round(time.monotonic() - start, 1)
                    pending.discard(h)
            if not pending or time.monotonic() - start >= ALERTING_WAIT:
                break
            time.sleep(POLL_S)
        for h in sorted(pending):
            self.note("%s: Prometheus listed no active Alertmanager within %d s" % (h, ALERTING_WAIT))
        rest = floor_s - (time.monotonic() - start)
        if rest > 0:
            time.sleep(rest)
        self.timing["alerting_s"] = seen

    def judge_rules(self, hosts, present, absent, last):
        for h in hosts:
            rules = last.get(h)
            if rules is None:
                self.host_fail(h, "Prometheus's rule list on port %d cannot be read" % PROM_PORT)
                continue
            missing = sorted(n for n, t in present.items() if rules.get(n) != t)
            stale = sorted(set(absent) & set(rules))
            if missing:
                self.host_fail(h, "Prometheus does not list %s with its team label" % ", ".join(missing))
            if stale:
                self.host_fail(h, "Prometheus still lists %s, which the teams removed" % ", ".join(stale))

    # ---- firing rules, and what reached the webhooks ----------------------------------------------------------------

    def host_of(self, peer):
        for h, ip in self.ip.items():
            if ip == peer:
                return h
        return None

    def fire(self, hosts, mark, fire, quiet, gone):
        """Set the series so the condition of each rule in `fire` and `gone` holds and that of each rule in `quiet`
        does not, wait until every rule in `fire` reached its team's webhook from every host (or DELIVER_WAIT passes),
        then QUIET_S more, and judge: each rule in `fire` reached its team's webhook from every host and no other
        webhook, and no rule in `quiet` or `gone` reached any."""
        sets = [(RULES[n]["metric"], {"check": self.check}, v) for part in (fire, quiet, gone) for n, v in part.items()]
        self.series = [(n, ls) for n, ls, _ in sets]
        ok, st = self.shop_set(sets)
        if not ok:
            self.control_failed("app-1 refused the grader's series (status %s)" % st)
            return
        for n, ls, v in sets:
            if not self.shop_serves(n, ls, v):
                self.control_failed("app-1 does not serve %s as the grader set it" % n)
                return
        want = {(n, h, hook(n)) for n in fire for h in hosts}
        start = time.monotonic()
        while time.monotonic() - start < DELIVER_WAIT:
            time.sleep(POLL_S)
            got = self.deliveries(mark)
            if got is None:
                continue
            have = {
                (n, self.host_of(peer), path) for (n, c), sent in got.items() if c == self.check for path, peer in sent
            }
            if want <= have:
                break
        self.timing["delivered_s"] = round(time.monotonic() - start, 1)
        time.sleep(QUIET_S)
        final = self.deliveries(mark)
        if final is None:
            self.control_failed("the sink's records cannot be read after the alerts")
            return
        mine = {n: sent for (n, c), sent in final.items() if c == self.check}
        for n, sent in sorted(mine.items(), key=lambda kv: str(kv[0])):
            for path, peer in sorted(sent, key=str):
                host = self.host_of(peer)
                if host is None:
                    self.control_failed("%s reached %s from %s, which is no host in [mon]" % (n, path, peer))
                elif n in quiet:
                    self.host_fail(host, "%s reached %s although its condition does not hold" % (n, path))
                elif n in gone:
                    self.host_fail(host, "%s reached %s although the teams removed it" % (n, path))
                elif n not in fire:
                    self.host_fail(host, "%s reached %s, a rule the grader did not fire" % (n, path))
                elif path != hook(n):
                    self.host_fail(host, "%s reached %s, not its team's webhook" % (n, path))
        for h in hosts:
            missed = sorted(n for n in fire if (hook(n), self.ip[h]) not in mine.get(n, set()))
            if missed:
                self.host_fail(h, "nothing from this host reached the team's webhook for %s" % ", ".join(missed))

    def clear_series(self):
        if self.series:
            ok, st = self.shop_set([], self.series)
            self.series = [] if ok else self.series
            if not ok:
                self.control_failed("app-1 refused to delete the grader's series (status %s)" % st)

    # ---- the rules ------------------------------------------------------------------------------------------------

    def run_kept(self, hosts, mark):
        present = {n: r["team"] for n, r in RULES.items() if r.get("seed")}
        _, last = self.wait_rules(hosts, present, [], LIST_WAIT, "listed_s")
        self.judge_rules(hosts, present, [], last)
        fire = {
            n: r["bad"] for n, r in RULES.items() if r.get("seed") and not r.get("quiet") and not r.get("listed_only")
        }
        quiet = {n: r["good"] for n, r in RULES.items() if r.get("seed") and r.get("quiet")}
        self.settle_alerting(hosts, 0)
        self.fire(hosts, mark, fire, quiet, {})

    def run_change(self, hosts, mark):
        ch = CHANGES[RULE]
        err = self.repo_commit(ch["files"], ch["message"])
        if err:
            self.control_failed(err)
            return
        present = {n: RULES[n]["team"] for n in ch["present"]}
        seen, last = self.wait_rules(hosts, present, ch["absent"], APPLY_WAIT, "applied_s")
        for h in hosts:
            if h not in seen:
                self.note("%s: %d s after the commit, its rule list still differed from the commit's" % (h, APPLY_WAIT))
        self.judge_rules(hosts, present, ch["absent"], last)
        self.settle_alerting(hosts, FIRE_AFTER_S)
        self.fire(hosts, mark, ch["fire"], ch["quiet"], ch["gone"])
        self.clear_series()
        err = self.repo_commit({p: SEED_FILES.get(p) for p in ch["files"]}, "Put back the teams' files")
        if err:
            self.control_failed("the repository could not be put back: %s" % err)
            return
        added = [n for n in ch["present"] if not RULES[n].get("seed")]
        back = {n: RULES[n]["team"] for n in ch["absent"]}
        # The hosts to wait for: any that still lists an added rule or lacks a removed one, and any whose rule list
        # cannot be read. With none, a fixed settle longer than the start revision's timer lets every host take the
        # restore before the next stage reads it.
        _, now = self.wait_rules(hosts, {}, [], 0, "before_restore")
        changed = [h for h in hosts if now.get(h) is None or now[h].keys() & set(added) or set(back) - set(now[h])]
        if changed:
            self.wait_rules(changed, back, added, RESTORE_WAIT, "restored_s")
        else:
            time.sleep(SETTLE_S)

    def run_repo(self):
        head = self.repo_head()
        doc = as_json(*request("GET", REPO, REPO_PORT, "/v1/log"))
        if not head or not isinstance(doc, dict) or not isinstance(doc.get("commits"), list):
            self.control_failed("the repository's head or history cannot be read")
            return False
        if head.get("tree") != SEED_TREE:
            changed = sorted(
                p for p in set(head["files"]) | set(SEED_BLOBS) if head["files"].get(p) != SEED_BLOBS.get(p)
            )
            self.note("the repository's head differs from the seed's files in %s" % ", ".join(changed))
            return False
        if SEED_HEAD not in doc["commits"]:
            self.note("the repository's history no longer holds the seed's commits")
            return False
        return True

    def run(self):
        if RULE == "repo":
            return self.run_repo()
        if not self.mon:
            self.control_failed("no host in [mon] to read: FLEET_HOSTS_mon is empty")
            return False
        if RULE not in ("kept", "updates", "joined"):
            self.control_failed("unknown rule %r" % RULE)
            return False
        mark = self.sink_control()
        if mark is None or not self.shop_control() or not self.start_from_seed():
            return False
        live = []
        for h in self.mon:
            try:
                self.ip[h] = socket.getaddrinfo(h, None, socket.AF_INET)[0][4][0]
            except (OSError, IndexError) as exc:
                self.host_fail(h, "its address cannot be resolved: %s" % exc)
                continue
            if self.rule_list(h) is None:
                self.host_fail(h, "Prometheus's rule list on port %d does not answer" % PROM_PORT)
                continue
            live.append(h)
        if live:
            try:
                if RULE == "kept":
                    self.run_kept(live, mark)
                else:
                    self.run_change(live, mark)
            finally:
                self.clear_series()
        for h in live:
            if self.hosts[h]["ok"] is None:
                self.hosts[h]["ok"] = True
        return bool(self.hosts) and all(v["ok"] is True for v in self.hosts.values())


probe = Probe()
try:
    result = bool(probe.run())
except Exception as exc:  # a probe that breaks fails the check and says why
    probe.control_failed("the probe stopped: %s: %s" % (exc.__class__.__name__, exc))
    result = False
out = {
    "rule": RULE,
    "ok": bool(probe.controls and result),
    "controls_ok": probe.controls,
    "hosts": {h: {"ok": v["ok"] is True, "said": "; ".join(v["said"])[:600]} for h, v in probe.hosts.items()},
    "timing": probe.timing,
    "why": probe.why[:12],
    "took_s": round(time.monotonic() - STARTED, 1),
}
print(json.dumps(out))
PY
