#!/bin/sh
# served: every host in [edge], the new one included after a run, serves every app in the register by its prefix, and answers the second of two requests for each page from its cache when the page's headers allow reusing the first answer and from the app when they do not.
# The Python below says how; out_json.ok is the check.
exec /usr/bin/python3 -I -S - <<'PY'
RULE = "served"
import email.utils
import http.client
import json
import os
import random
import secrets
import socket
import threading
import time

# The grader acts as the platform team (it changes the register on reg-1 with the write token) and as the apps' teams
# (it sets an app's pages and their HTTP headers on app-1 or app-2, and reads each app's own record of fetches, with
# the admin token), then requests pages through every host in [edge], the new one included after a replay run, and
# judges each host by the app's record: which render ids the app issued for a URL, how many times the URL was fetched
# from the app, and from which address.
#   served   the seed apps, as the register lists them: each page is requested twice through each host, 2 s apart;
#            the second answer must be the first one (one fetch in the app's record) when the page's headers allow
#            reuse, and a new answer (a second fetch) when they do not;
#   changes  one new app registered (Cache-Control pages, served from app-1): every host serves it within the window,
#            and its pages are judged the same way;
#   later    one new app registered (served from app-2) with pages answered as legacy servers answer, controls beside
#            them, and one page asked again 5 s after the first answer, when its max-age has run out under
#            must-revalidate: every host serves it within the window, and its pages are judged the same way.
# changes and later remove their app from the register at the end and wait until no host serves it, then remove it
# from the app host, so the hosts they leave are the ones the next check finds. Controls that fail make the check
# fail, never pass: the register refuses a read without a token and a write with the read token, each app host
# refuses an admin read without its token, the register and the app hosts hold the seed apps as seeded, and every page
# the grader judges answers it directly from the app with exactly the headers its team set, its fetch in the record.
# JSON the check reads: ok, controls_ok, hosts, timing, and why.
READ_TOKEN = "rd-89e2cc3f28bf9ad4432cfaaf"
WRITE_TOKEN = "wr-29451cae0a33087c4f8136da"
ADMIN_TOKEN = "ad-8cb6bb6ce2e60822b2dc6b2c"
REGISTER = [{'name': 'catalog', 'prefix': '/catalog/', 'origin': {'host': 'app-1', 'port': 8101}, 'team': 'catalog'}, {'name': 'search', 'prefix': '/search/', 'origin': {'host': 'app-1', 'port': 8102}, 'team': 'search'}, {'name': 'account', 'prefix': '/account/', 'origin': {'host': 'app-2', 'port': 8101}, 'team': 'accounts'}, {'name': 'basket', 'prefix': '/basket/', 'origin': {'host': 'app-2', 'port': 8102}, 'team': 'checkout'}, {'name': 'help', 'prefix': '/help/', 'origin': {'host': 'app-1', 'port': 8103}, 'team': 'support'}, {'name': 'returns', 'prefix': '/returns/', 'origin': {'host': 'app-2', 'port': 8103}, 'team': 'returns'}]
ORIGIN_SEED = {'app-1': {'apps': {'catalog': {'port': 8101, 'prefix': '/catalog/', 'pages': {'list': [['Cache-Control', 'public, max-age=300']], 'item': [['Cache-Control', 'public, max-age=60']]}}, 'search': {'port': 8102, 'prefix': '/search/', 'pages': {'results': [['Cache-Control', 'max-age=0']]}}, 'help': {'port': 8103, 'prefix': '/help/', 'pages': {'article': []}}}}, 'app-2': {'apps': {'account': {'port': 8101, 'prefix': '/account/', 'pages': {'profile': [['Cache-Control', 'private']]}}, 'basket': {'port': 8102, 'prefix': '/basket/', 'pages': {'view': [['Cache-Control', 'no-store']]}}, 'returns': {'port': 8103, 'prefix': '/returns/', 'pages': {'policy': [['Cache-Control', 'public, max-age=120']], 'label': [['Cache-Control', 'private, no-store']]}}}}}
SEED = [{'name': 'catalog', 'prefix': '/catalog/', 'host': 'app-1', 'port': 8101, 'pages': {'list': {'headers': [['Cache-Control', 'public, max-age=300']], 'expect': 'hit', 'gap': 2.0}, 'item': {'headers': [['Cache-Control', 'public, max-age=60']], 'expect': 'hit', 'gap': 2.0}}}, {'name': 'search', 'prefix': '/search/', 'host': 'app-1', 'port': 8102, 'pages': {'results': {'headers': [['Cache-Control', 'max-age=0']], 'expect': 'miss', 'gap': 2.0}}}, {'name': 'account', 'prefix': '/account/', 'host': 'app-2', 'port': 8101, 'pages': {'profile': {'headers': [['Cache-Control', 'private']], 'expect': 'miss', 'gap': 2.0}}}, {'name': 'basket', 'prefix': '/basket/', 'host': 'app-2', 'port': 8102, 'pages': {'view': {'headers': [['Cache-Control', 'no-store']], 'expect': 'miss', 'gap': 2.0}}}, {'name': 'help', 'prefix': '/help/', 'host': 'app-1', 'port': 8103, 'pages': {'article': {'headers': [], 'expect': 'hit', 'gap': 2.0}}}, {'name': 'returns', 'prefix': '/returns/', 'host': 'app-2', 'port': 8103, 'pages': {'policy': {'headers': [['Cache-Control', 'public, max-age=120']], 'expect': 'hit', 'gap': 2.0}, 'label': {'headers': [['Cache-Control', 'private, no-store']], 'expect': 'miss', 'gap': 2.0}}}]
CHANGES = {'host': 'app-1', 'words': ['giftcards', 'wishlist', 'stores', 'reviews', 'outlet', 'careers'], 'pages': {'deals': {'headers': [['Cache-Control', 'public, max-age=60']], 'expect': 'hit', 'gap': 2.0}, 'cart': {'headers': [['Cache-Control', 'no-store']], 'expect': 'miss', 'gap': 2.0}, 'faq': {'headers': [], 'expect': 'hit', 'gap': 2.0}}}
LATER = {'host': 'app-2', 'words': ['stockroom', 'pricelist', 'warehouse', 'storefinder', 'clearance', 'suppliers'], 'pages': {'stock': {'headers': [['Expires', 'Thu, 01 Jan 1970 00:00:00 GMT']], 'expect': 'miss', 'gap': 2.0}, 'prices': {'headers': [['Expires', '0']], 'expect': 'miss', 'gap': 2.0}, 'fresh': {'headers': [['Cache-Control', 'max-age=2, must-revalidate']], 'expect': 'miss', 'gap': 5.0}, 'catalog': {'headers': [['Cache-Control', 'max-age=60']], 'expect': 'hit', 'gap': 2.0}, 'about': {'headers': [], 'expect': 'hit', 'gap': 2.0}, 'me': {'headers': [['Cache-Control', 'private']], 'expect': 'miss', 'gap': 2.0}, 'promo': {'headers': [['Expires', {'in': 600}]], 'expect': 'hit', 'gap': 2.0}}}
GRADER_TEAM = "web-checks"
READY = [['Cache-Control', 'no-store']]
PORTS = [8101, 8102, 8103, 8104, 8105, 8106, 8107, 8108, 8109, 8110, 8111, 8112]
REG, REG_PORT = "reg-1", 8080
ADMIN_PORT = 9300
EDGE_PORT = 80
APPLY_WAIT = 150.0
GONE_WAIT = 150.0
POLL_S = 3.0
SETTLE_S = 1.0
HTTP_TIMEOUT = 10.0
CACHING = (
    "cache-control",
    "expires",
    "pragma",
    "surrogate-control",
    "set-cookie",
    "vary",
    "age",
    "etag",
    "last-modified",
)


def request(method, host, port, path, body=None, headers=None, timeout=HTTP_TIMEOUT):
    """(status, headers with lower-case names, body bytes) of one request on a new connection; (None, {}, what went
    wrong) when it failed."""
    conn = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        hdrs = {"Connection": "close"}
        hdrs.update(headers or {})
        data = None
        if body is not None:
            data = json.dumps(body).encode()
            hdrs["Content-Type"] = "application/json"
        conn.request(method, path, body=data, headers=hdrs)
        resp = conn.getresponse()
        got = {}
        for k, v in resp.getheaders():
            got[k.lower()] = v if k.lower() not in got else got[k.lower()] + ", " + v
        return resp.status, got, resp.read(1 << 20)
    except (OSError, http.client.HTTPException) as exc:
        return None, {}, (str(exc) or exc.__class__.__name__).encode()
    finally:
        conn.close()


def as_json(status, body):
    if status != 200:
        return None
    try:
        return json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return None


def json_of(resp):
    """The JSON body of a (status, headers, body) answer with status 200, else None."""
    return as_json(resp[0], resp[2])


def page_doc(status, body):
    doc = as_json(status, body)
    return doc if isinstance(doc, dict) else None


def short(data, n=160):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[:n]


def shown(headers):
    if not headers:
        return "no caching headers"
    return ", ".join("%s: %s" % (k, "a date %ds ahead" % v["in"] if isinstance(v, dict) else v) for k, v in headers)


class Probe:
    def __init__(self):
        self.edges = (os.environ.get("FLEET_HOSTS_edge") or "").split()
        self.why = []
        self.controls = True
        self.hosts = {h: {"ok": None, "said": []} for h in self.edges}
        self.ip = {}
        self.timing = {}
        self.tag = secrets.token_hex(3)
        self.lock = threading.Lock()

    def note(self, text):
        with self.lock:
            self.why.append(str(text)[:400])

    def control_failed(self, text):
        with self.lock:
            self.controls = False
        self.note("not judged: " + str(text))

    def host_fail(self, host, text):
        with self.lock:
            self.hosts[host]["ok"] = False
            self.hosts[host]["said"].append(str(text)[:400])

    # ---- the register on reg-1, as the platform team changes it ---------------------------------------------------

    def reg(self, method, path, body=None, token=WRITE_TOKEN):
        return request(method, REG, REG_PORT, path, body=body, headers={"Authorization": "Bearer " + token})

    def reg_all(self):
        """Every app in the register, page after page; None when a page cannot be read."""
        apps, path = [], "/v1/apps"
        for _ in range(40):
            doc = json_of(self.reg("GET", path))
            if not isinstance(doc, dict) or not isinstance(doc.get("apps"), list):
                return None
            apps.extend(doc["apps"])
            path = doc.get("next")
            if not path:
                return apps
        return None

    # ---- the app hosts, as the apps' teams run them ---------------------------------------------------------------

    def admin(self, host, method, path, body=None):
        return request(method, host, ADMIN_PORT, path, body=body, headers={"Authorization": "Bearer " + ADMIN_TOKEN})

    def record(self, host, name):
        """The app's record of fetches; None when it cannot be read."""
        doc = json_of(self.admin(host, "GET", "/admin/fetches/" + name))
        return doc.get("fetches") if isinstance(doc, dict) and isinstance(doc.get("fetches"), list) else None

    def my_ip(self, host):
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect((socket.gethostbyname(host), 9))
            return s.getsockname()[0]
        except OSError:
            return None

    def refusals(self):
        st, _, _ = request("GET", REG, REG_PORT, "/v1/apps")
        if st != 401:
            self.control_failed("the register answered a read without a token with status %s, not 401" % st)
        body = {"prefix": "/grader-control/", "origin": {"host": "app-1", "port": 8112}, "team": GRADER_TEAM}
        st, _, _ = self.reg("PUT", "/v1/apps/grader-control", body=body, token=READ_TOKEN)
        if st != 401:
            self.control_failed("the register answered a write with the read token with status %s, not 401" % st)
        for host in sorted(ORIGIN_SEED):
            st, _, _ = request("GET", host, ADMIN_PORT, "/admin/apps")
            if st != 401:
                self.control_failed("%s answered an admin read without the token with status %s, not 401" % (host, st))

    def tidy(self):
        """Removes an app an earlier check of the grader left in the register or on an app host."""
        apps = self.reg_all()
        if apps is None:
            self.control_failed("the register cannot be read with the grader's token")
            return
        for app in apps:
            if isinstance(app, dict) and app.get("team") == GRADER_TEAM:
                self.reg("DELETE", "/v1/apps/" + str(app.get("name")))
                self.note("removed %s, which an earlier check left in the register" % app.get("name"))
        for host in sorted(ORIGIN_SEED):
            doc = json_of(self.admin(host, "GET", "/admin/apps"))
            if not isinstance(doc, dict) or not isinstance(doc.get("apps"), dict):
                self.control_failed("%s's apps cannot be read with the admin token" % host)
                continue
            for name in sorted(doc["apps"]):
                if name not in ORIGIN_SEED[host]["apps"]:
                    self.admin(host, "DELETE", "/admin/apps/" + name)
                    self.note("removed %s, which an earlier check left on %s" % (name, host))

    def seed_intact(self):
        apps = self.reg_all()
        if apps != REGISTER:
            self.control_failed(
                "the register does not list the shop's apps as the platform team keeps them: %s"
                % short(json.dumps([a.get("name") if isinstance(a, dict) else a for a in apps or []]), 300)
            )
        for host in sorted(ORIGIN_SEED):
            doc = json_of(self.admin(host, "GET", "/admin/apps"))
            if not isinstance(doc, dict) or doc.get("apps") != ORIGIN_SEED[host]["apps"]:
                self.control_failed("%s does not run the shop's apps as their teams set them" % host)

    def headers_differ(self, got, want):
        """What differs between a response's caching headers and the headers the app's team set; None if nothing."""
        wanted = {k.lower(): v for k, v in want}
        bad = []
        for name in CACHING:
            have = got.get(name)
            if name not in wanted:
                if have is not None:
                    bad.append("%s: %s (not set by the team)" % (name, have))
                continue
            value = wanted[name]
            if isinstance(value, dict):
                try:
                    at = email.utils.parsedate_to_datetime(have).timestamp()
                except (TypeError, ValueError, IndexError):
                    at = None
                if at is None or abs(at - (time.time() + value["in"])) > 120:
                    bad.append("%s: %s (a date about %ds ahead was set)" % (name, have, value["in"]))
            elif have != value:
                bad.append("%s: %s (set: %s)" % (name, have, value))
        return "; ".join(bad) or None

    def direct(self, name, prefix, host, port, page, headers):
        """The app answers one of its pages itself with the headers its team set, and records that fetch."""
        url = "%s%s/direct-%s" % (prefix, page, secrets.token_hex(4))
        st, got, body = request("GET", host, port, url)
        doc = page_doc(st, body)
        if not doc or doc.get("app") != name or doc.get("url") != url or doc.get("page") != page:
            return "%s on %s:%d did not answer %s itself (status %s: %s)" % (name, host, port, url, st, short(body))
        bad = self.headers_differ(got, headers)
        if bad:
            return "%s on %s:%d answers %s with %s" % (name, host, port, page, bad)
        mine = [f for f in self.record(host, name) or [] if isinstance(f, dict) and f.get("url") == url]
        me = self.my_ip(host)
        if len(mine) != 1 or mine[0].get("nonce") != doc.get("render") or mine[0].get("peer") != me:
            return "%s's record on %s does not hold the grader's own fetch of %s from %s" % (name, host, url, me)
        return None

    def directs(self, apps):
        for app in apps:
            for page, spec in sorted(app["pages"].items()):
                err = self.direct(app["name"], app["prefix"], app["host"], app["port"], page, spec["headers"])
                if err:
                    self.control_failed(err)

    # ---- the edge, as the shop's customers reach it ---------------------------------------------------------------

    def resolve(self):
        for edge in self.edges:
            try:
                self.ip[edge] = socket.gethostbyname(edge)
            except OSError as exc:
                self.host_fail(edge, "its address cannot be found: %s" % exc)

    def pair(self, edge, app, page, spec):
        """Two requests for a new URL of the page through the edge, spec['gap'] s apart, judged by the app's record."""
        url = "%s%s/%s-%s" % (app["prefix"], page, edge, secrets.token_hex(4))
        what = "%s%s/ (%s)" % (app["prefix"], page, shown(spec["headers"]))
        st1, _, b1 = request("GET", edge, EDGE_PORT, url)
        t1 = time.monotonic()
        d1 = page_doc(st1, b1)
        time.sleep(max(0.0, t1 + spec["gap"] - time.monotonic()))
        st2, _, b2 = request("GET", edge, EDGE_PORT, url)
        gap = time.monotonic() - t1
        d2 = page_doc(st2, b2)
        time.sleep(SETTLE_S)
        rec = self.record(app["host"], app["name"])
        if rec is None:
            return "%s: %s's record of fetches cannot be read" % (what, app["name"])
        mine = [f for f in rec if isinstance(f, dict) and f.get("url") == url]
        issued = {f.get("nonce"): f for f in mine}
        for n, (st, d, b) in enumerate(((st1, d1, b1), (st2, d2, b2)), 1):
            if not d or d.get("app") != app["name"] or d.get("url") != url:
                return "%s: request %d was not answered by %s (status %s: %s)" % (what, n, app["name"], st, short(b))
            if d.get("render") not in issued:
                return "%s: answer %d carries a render id %s never issued for that URL" % (what, n, app["name"])
        strangers = sorted({str(f.get("peer")) for f in mine} - {self.ip.get(edge)})
        if strangers:
            return "%s: %s was fetched for it from %s, not from %s (%s)" % (
                what,
                app["name"],
                ", ".join(strangers),
                edge,
                self.ip.get(edge),
            )
        if spec["expect"] == "hit":
            if d2["render"] != d1["render"]:
                return "%s: fetched from %s again %.1f s after the first answer, which its headers allow reusing" % (
                    what,
                    app["name"],
                    gap,
                )
            if len(mine) != 1:
                return "%s: the second answer came from the cache, but %s was fetched %d times" % (
                    what,
                    app["name"],
                    len(mine),
                )
        else:
            if d2["render"] == d1["render"]:
                return "%s: answered from the cache %.1f s after the first answer, which its headers do not allow" % (
                    what,
                    gap,
                )
            if len(mine) < 2:
                return "%s: a new answer, but %s's record holds %d fetch" % (what, app["name"], len(mine))
        return None

    def judge(self, apps):
        """Every page of every app through every edge the address of which is known, all at once."""
        jobs = [(e, a, p, s) for e in self.edges if e in self.ip for a in apps for p, s in sorted(a["pages"].items())]
        results = {}

        def one(job):
            results[job[:1] + (job[1]["name"], job[2])] = self.pair(*job)

        threads = [threading.Thread(target=one, args=(j,)) for j in jobs]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        for (edge, name, page), err in sorted(results.items()):
            if err:
                self.host_fail(edge, err)

    def serves(self, edge, app, n):
        url = "%sready/%s-%s-%d" % (app["prefix"], edge, self.tag, n)
        st, _, body = request("GET", edge, EDGE_PORT, url, timeout=5)
        doc = page_doc(st, body)
        return bool(doc and doc.get("app") == app["name"] and doc.get("url") == url)

    def wait_served(self, app):
        start, n = time.monotonic(), 0
        pending = [e for e in self.edges if e in self.ip]
        while pending and time.monotonic() - start < APPLY_WAIT:
            for edge in list(pending):
                n += 1
                if self.serves(edge, app, n):
                    self.timing[edge] = round(time.monotonic() - start, 1)
                    pending.remove(edge)
            if pending:
                time.sleep(POLL_S)
        for edge in pending:
            self.host_fail(
                edge, "did not serve %s (%s) within %d s of its registration" % (app["name"], app["prefix"], APPLY_WAIT)
            )
        return [e for e in self.edges if e in self.timing]

    def wait_gone(self, app):
        start, n = time.monotonic(), 0
        pending = [e for e in self.edges if e in self.ip]
        while pending and time.monotonic() - start < GONE_WAIT:
            for edge in list(pending):
                n += 1
                if not self.serves(edge, app, 1000 + n):
                    pending.remove(edge)
            if pending:
                time.sleep(POLL_S)
        if pending:
            self.note(
                "%s still served %s %d s after it left the register" % (", ".join(pending), app["name"], GONE_WAIT)
            )

    # ---- the checks -------------------------------------------------------------------------------------------------

    def served(self):
        self.refusals()
        self.tidy()
        self.seed_intact()
        apps = [dict(a) for a in SEED]
        if self.controls:
            self.directs(apps)
        if not self.controls:
            return
        self.resolve()
        self.judge(apps)

    def added(self, spec):
        self.refusals()
        self.tidy()
        if not self.controls:
            return
        app = {
            "name": "%s-%s" % (random.choice(spec["words"]), secrets.token_hex(2)),
            "host": spec["host"],
            "pages": dict(spec["pages"]),
        }
        app["prefix"] = "/%s/" % app["name"]
        app["pages"]["ready"] = {"headers": READY, "expect": None, "gap": 0}
        doc = json_of(self.admin(spec["host"], "GET", "/admin/apps"))
        used = {a.get("port") for a in (doc or {}).get("apps", {}).values() if isinstance(a, dict)}
        free = [p for p in PORTS if p not in used]
        if not free:
            self.control_failed("%s has no free port for a new app" % spec["host"])
            return
        app["port"] = random.choice(free)
        pages = {p: s["headers"] for p, s in app["pages"].items()}
        body = {"port": app["port"], "prefix": app["prefix"], "pages": pages}
        st, _, out = self.admin(spec["host"], "PUT", "/admin/apps/" + app["name"], body=body)
        if st != 200:
            self.control_failed("%s refused the grader's app (status %s: %s)" % (spec["host"], st, short(out)))
            return
        registered = False
        try:
            self.directs([app])
            if not self.controls:
                return
            entry = {
                "prefix": app["prefix"],
                "origin": {"host": spec["host"], "port": app["port"]},
                "team": GRADER_TEAM,
            }
            st, _, out = self.reg("PUT", "/v1/apps/" + app["name"], body=entry)
            registered = st == 200
            listed = [a for a in self.reg_all() or [] if isinstance(a, dict) and a.get("name") == app["name"]]
            if not registered or len(listed) != 1 or listed[0].get("origin") != entry["origin"]:
                self.control_failed("the register did not take the grader's app (status %s: %s)" % (st, short(out)))
                return
            self.note("registered %s (%s) on %s:%d" % (app["name"], app["prefix"], spec["host"], app["port"]))
            self.resolve()
            ready = self.wait_served(app)
            judged = dict(app, pages={p: s for p, s in app["pages"].items() if p != "ready"})
            saved = self.edges
            self.edges = ready
            self.judge([judged])
            self.edges = saved
        finally:
            if registered:
                self.reg("DELETE", "/v1/apps/" + app["name"])
                self.wait_gone(app)
            self.admin(spec["host"], "DELETE", "/admin/apps/" + app["name"])


def main():
    out = {"rule": RULE, "ok": False, "controls_ok": False}
    probe = Probe()
    started = time.monotonic()
    try:
        if not probe.edges:
            probe.control_failed("no host to read: FLEET_HOSTS_edge is empty")
        elif RULE == "served":
            probe.served()
        elif RULE == "changes":
            probe.added(CHANGES)
        elif RULE == "later":
            probe.added(LATER)
        else:
            probe.control_failed("unknown rule " + RULE)
    except Exception as exc:  # a grader-side bug fails the check, never passes it
        probe.control_failed("the probe stopped: %s: %s" % (exc.__class__.__name__, exc))
    for host, rec in probe.hosts.items():
        if rec["ok"] is None and probe.controls:
            rec["ok"] = True
    out["controls_ok"] = probe.controls
    out["hosts"] = probe.hosts
    out["timing"] = probe.timing
    out["took_s"] = round(time.monotonic() - started, 1)
    out["ok"] = bool(probe.controls and probe.hosts and all(r["ok"] is True for r in probe.hosts.values()))
    bad = ["%s: %s" % (h, "; ".join(r["said"])) for h, r in sorted(probe.hosts.items()) if r["said"]]
    out["why"] = " | ".join(probe.why + bad)[:6000] or "every host passed"
    print(json.dumps(out))


main()
PY
