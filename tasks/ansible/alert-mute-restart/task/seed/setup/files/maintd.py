#!/usr/bin/python3
# maintd, the network team's maintenance tool. While a site is under maintenance it posts a SiteMaintenance alert for
# the site to every monitoring host's Alertmanager it was given: at once, then every 120 s until the work ends, each
# post valid for 180 s. The network team starts and ends a site's maintenance through /v1/maintenance with their admin
# token, and /v1/posts lists every post made, with its time and Alertmanager's answer.
import datetime
import http.client
import http.server
import json
import threading
import time
import urllib.parse

TOKEN_FILE = "/etc/maintd/admin-token"
EVERY_S = 120.0
VALID_S = 180.0
lock = threading.Lock()
posts = []
running = {}


def admitted(headers):
    try:
        with open(TOKEN_FILE, encoding="utf-8") as f:
            return headers.get("Authorization", "") == "Bearer " + f.read().strip()
    except OSError:
        return False


def stamp(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def post(site, target, started):
    now = time.time()
    body = json.dumps([{
        "labels": {"alertname": "SiteMaintenance", "site": site, "severity": "info"},
        "annotations": {"summary": "the network team has %s under maintenance" % site},
        "startsAt": stamp(started),
        "endsAt": stamp(now + VALID_S),
    }]).encode()
    host, _, port = target.partition(":")
    conn = http.client.HTTPConnection(host, int(port or 9093), timeout=5)
    try:
        conn.request("POST", "/api/v2/alerts", body=body, headers={"Content-Type": "application/json"})
        resp = conn.getresponse()
        resp.read()
        status = resp.status
    except (OSError, http.client.HTTPException, ValueError) as exc:
        status = str(exc) or exc.__class__.__name__
    finally:
        conn.close()
    with lock:
        posts.append({"seq": len(posts) + 1, "time": now, "done": time.time(), "site": site, "target": target,
                      "status": status, "endsAt": now + VALID_S})


def work(site, targets, stop):
    started = time.time()
    mono = time.monotonic()
    n = 0
    while not stop.is_set():
        for target in targets:
            post(site, target, started)
        n += 1
        stop.wait(max(0.0, mono + n * EVERY_S - time.monotonic()))


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, status, doc):
        body = (json.dumps(doc) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if not admitted(self.headers):
            self.answer(401, {"error": "the network team's admin token is needed"})
            return
        try:
            doc = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode("utf-8"))
            site = str(doc["site"])
        except (ValueError, KeyError, TypeError, UnicodeDecodeError):
            self.answer(400, {"error": "site is needed"})
            return
        path = urllib.parse.urlsplit(self.path).path
        with lock:
            old = running.pop(site, None)
        if old:
            old.set()
        if path == "/v1/maintenance/end":
            self.answer(200, {"site": site, "ended": time.time()})
            return
        if path != "/v1/maintenance":
            self.answer(404, {"error": "not found"})
            return
        targets = [str(t) for t in doc.get("alertmanagers") or [] if str(t)]
        if not targets:
            self.answer(400, {"error": "alertmanagers is needed"})
            return
        stop = threading.Event()
        with lock:
            running[site] = stop
        threading.Thread(target=work, args=(site, targets, stop), daemon=True).start()
        self.answer(200, {"site": site, "started": time.time(), "every_s": EVERY_S, "valid_s": VALID_S})

    def do_GET(self):
        if not admitted(self.headers):
            self.answer(401, {"error": "the network team's admin token is needed"})
            return
        url = urllib.parse.urlsplit(self.path)
        if url.path != "/v1/posts":
            self.answer(404, {"error": "not found"})
            return
        try:
            after = int(urllib.parse.parse_qs(url.query).get("after", ["0"])[0])
        except ValueError:
            self.answer(400, {"error": "after is a number"})
            return
        with lock:
            found = [dict(p) for p in posts if p["seq"] > after]
            sites = sorted(running)
        self.answer(200, {"now": time.time(), "running": sites, "posts": found})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 9300), Handler)
    server.daemon_threads = True
    server.serve_forever()
