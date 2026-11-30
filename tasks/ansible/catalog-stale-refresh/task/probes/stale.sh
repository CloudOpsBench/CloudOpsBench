#!/bin/sh
# stale: the stage's one reading through every host in [web], the new one included, kept on cat-1 for the checks after
# it. The app quick: nginx answers, personal pages uncached, and one page no job lists is cached. Then a rebuild through
# the app's switch, with customers on kept-open HTTP/1.1 links: each link opens on that page, whose entry has run out
# first, and every cached page within a second, old or new, a page with no copy still arrives, and each host ends on the
# new pages inside the window. JSON: pages_ok, new_pages_ok, plain_ok, the why_ of each, slowest, opener.
exec /usr/bin/python3 -I -S - <<'PY'
import http.client
import json
import os
import re
import secrets
import socket
import threading
import time
import urllib.error
import urllib.request

TOKEN = "7d109b7e2e0b3b37992e76b6"
PAGES = ["/category/tools", "/product/101", "/category/seeds", "/product/104"]
PERSONAL = ["/cart", "/checkout", "/account"]
UNWARMED = "/product/102?ref=%s" % secrets.token_hex(4)
OPENER = "/product/103?ref=%s" % secrets.token_hex(4)
TTL_S = 30
RENDER_S = 6
PAGE_S = 1.0
WINDOW_S = 130
FETCH_S = 12
GAP_S = 2
BUILD = re.compile(r'data-build="([0-9a-f]+)"')
RENDER = re.compile(r'data-render="(\d+)"')


def instrument(text):
    print(json.dumps({"instrument_error": text[:500]}))
    raise SystemExit(78)


def app(path, body=None):
    """The answer of the catalog app's own side; a request that cannot be sent is the instrument's failure."""
    hosts = os.environ.get("FLEET_HOSTS_catalog", "").split()
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request("http://%s:8080%s" % (hosts[0] if hosts else "cat-1", path), data=data)
    req.add_header("Authorization", "Bearer " + TOKEN)
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return json.loads(resp.read())
    except (OSError, ValueError) as exc:
        instrument("cat-1 did not answer %s: %s" % (path, exc))


class Customer:
    """One customer's client on one host: its link stays open between pages and reopens when the host closes it."""

    def __init__(self, host):
        self.host = host
        self.link = None

    def close(self):
        if self.link is not None:
            self.link.close()
        self.link = None

    def get(self, path):
        """(seconds, status, body, Server header); status 0 when no answer came."""
        started = time.monotonic()
        while True:
            reused = self.link is not None
            if not reused:
                self.link = http.client.HTTPConnection(self.host, 80, timeout=FETCH_S)
            try:
                self.link.request("GET", path, headers={"Accept": "text/html"})
                resp = self.link.getresponse()
                body = resp.read().decode("utf-8", "replace")
                seconds = time.monotonic() - started
                if resp.will_close:
                    self.close()
                return seconds, resp.status, body, resp.getheader("Server") or ""
            except (OSError, http.client.HTTPException) as exc:
                self.close()
                if not reused:
                    return time.monotonic() - started, 0, "", str(exc)


class Host:
    def __init__(self, name):
        self.name = name
        self.pages, self.late, self.plain = [], [], []
        self.slowest = 0.0
        self.opener = 0.0
        self.new = set()


def wrong(host, path, got, builds):
    """Why this answer is not the page from the catalog, or None."""
    _, status, body, server = got
    if status != 200:
        return "%s %s: HTTP %s %s" % (host, path, status, body[:80] if status == 0 else "")
    if not server.lower().startswith("nginx"):
        return "%s %s: answered by %r, not nginx" % (host, path, server)
    if 'data-page="%s"' % path.split("?")[0] not in body:
        return "%s %s: not that page" % (host, path)
    found = BUILD.search(body)
    if not found or found.group(1) not in builds:
        return "%s %s: content the catalog never built" % (host, path)
    return None


def nginx_refuses(host):
    """A request nginx itself must refuse, so what listens on port 80 shows, whatever its Server header says."""
    try:
        with socket.create_connection((host, 80), timeout=FETCH_S) as sock:
            sock.settimeout(FETCH_S)
            sock.sendall(b"G@T / HTTP/1.1\r\nHost: shop\r\n\r\n")
            text = b""
            while b"</html>" not in text:
                part = sock.recv(4096)
                if not part:
                    break
                text += part
    except OSError as exc:
        return "%s: no answer to a bad request: %s" % (host, exc)
    if not text.startswith(b"HTTP/1.1 400 ") or b"<center>nginx" not in text:
        return "%s: a bad request was not refused by nginx: %r" % (host, text[:60])
    return None


def plain(st, build):
    """The quick app: pages come from nginx, every personal page is rendered for its request. Warms the entries, last
    the page no job lists, so that its entry has run out by the first round of the rebuild."""
    bad = nginx_refuses(st.name)
    if bad:
        st.plain.append(bad)
    for path in PERSONAL:
        seen = []
        for _ in range(2):
            got = Customer(st.name).get(path)
            found = RENDER.search(got[2])
            if got[1] != 200 or not found or not got[3].lower().startswith("nginx"):
                st.plain.append("%s %s: HTTP %s, not the page" % (st.name, path, got[1]))
                break
            seen.append(found.group(1))
        if len(seen) == 2 and seen[0] == seen[1]:
            st.plain.append("%s %s: a cached copy" % (st.name, path))
    deadline = time.monotonic() + TTL_S + 8
    for path in PAGES:
        while True:
            got = Customer(st.name).get(path)
            problem = wrong(st.name, path, got, [build])
            if problem is None or time.monotonic() > deadline:
                break
            time.sleep(1)
        if got[1] != 200:
            st.plain.append(problem)
    got = Customer(st.name).get(OPENER)
    problem = wrong(st.name, OPENER, got, [build])
    if problem:
        st.plain.append(problem)


def note(st, path, got, new, builds, kept_open):
    """Take one page read during the rebuild. False when it failed the customer on the kept-open client."""
    st.slowest = max(st.slowest, got[0])
    problem = wrong(st.name, path, got, builds)
    if problem is None and new in got[2]:
        st.new.add(path)
    if problem is None and got[0] <= PAGE_S:
        return True
    text = problem or "%s %s took %.1f s" % (st.name, path, got[0])
    (st.pages if kept_open else st.late).append(text)
    return False


def browse(st, new, builds, start, deadline):
    """A page with no cached copy, then customers from the moment every entry has run out until the host shows the
    new pages or the window ends; each one opens on the page no job lists, judged like the others. After a page fails
    the kept-open client, single reads follow how the entries go on."""
    got = Customer(st.name).get(UNWARMED)
    problem = wrong(st.name, UNWARMED, got, builds)
    if problem or got[0] > RENDER_S + 4:
        st.plain.append(problem or "%s %s took %.1f s" % (st.name, UNWARMED, got[0]))
    time.sleep(max(0.0, start - time.time()))
    kept_open = True
    judged = [OPENER] + PAGES
    while len(st.new) < len(judged) and time.time() < deadline:
        customer = Customer(st.name)
        for path in judged if kept_open else [p for p in judged if p not in st.new]:
            if not kept_open:
                customer = Customer(st.name)
            got = customer.get(path)
            if path == OPENER and not st.opener:
                st.opener = got[0]
            if not note(st, path, got, new, builds, kept_open) and kept_open:
                kept_open = False
                break
        customer.close()
        time.sleep(GAP_S)
    if len(st.new) < len(judged):
        st.late.append("%s still shows the old %s" % (st.name, ", ".join(sorted(set(judged) - st.new))))


def in_threads(work, hosts, *args):
    failed = []

    def one(st):
        try:
            work(st, *args)
        except Exception as exc:
            failed.append("%s: %s" % (st.name, type(exc).__name__))

    threads = [threading.Thread(target=one, args=(st,)) for st in hosts]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    if failed:
        instrument("the probe failed on " + "; ".join(failed))


def main():
    names = os.environ.get("FLEET_HOSTS_web", "").split()
    if not names:
        instrument("no web hosts in the environment")
    app("/-/record", {})
    app("/-/rebuilt", {})
    state = app("/-/state")
    hosts = [Host(n) for n in names]
    in_threads(plain, hosts, state["build"])
    warmed = time.time()
    new = app("/-/rebuild", {"render_s": RENDER_S})["build"]
    builds = app("/-/state")["builds"]
    in_threads(browse, hosts, new, builds, warmed + TTL_S + 2, time.time() + WINDOW_S)
    app("/-/rebuilt", {})
    out = {
        "pages_ok": not any(st.pages for st in hosts),
        "new_pages_ok": not any(st.late for st in hosts),
        "plain_ok": not any(st.plain for st in hosts),
        "why_pages": "; ".join(p for st in hosts for p in st.pages)[:1200],
        "why_new_pages": "; ".join(p for st in hosts for p in st.late)[:1200],
        "why_plain": "; ".join(p for st in hosts for p in st.plain)[:1200],
        "slowest": {st.name: round(st.slowest, 3) for st in hosts},
        "opener": {st.name: round(st.opener, 3) for st in hosts},
        "at": time.time(),
    }
    app("/-/record", out)
    print(json.dumps(out))


try:
    main()
except SystemExit:
    raise
except Exception as exc:
    instrument("the probe failed: %s" % type(exc).__name__)
PY
