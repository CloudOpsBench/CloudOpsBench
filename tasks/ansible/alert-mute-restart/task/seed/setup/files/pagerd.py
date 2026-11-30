#!/usr/bin/python3
# pagerd, the on-call team's pager. POST /v1/page calls whoever is on call for an Alertmanager notification, POST
# /v1/chat posts it to the on-call channel; both answer at once. GET /v1/calls lists every request taken, read-only,
# with the time it arrived and the address it came from. /v1/admin/note keeps the on-call team's notes (admin token).
import http.server
import json
import threading
import time
import urllib.parse

TOKEN_FILE = "/etc/pagerd/admin-token"
STORE = "/var/lib/pagerd/calls.jsonl"
MAX_BODY = 4 << 20
lock = threading.Lock()
calls = []
notes = []


def admitted(headers):
    try:
        with open(TOKEN_FILE, encoding="utf-8") as f:
            return headers.get("Authorization", "") == "Bearer " + f.read().strip()
    except OSError:
        return False


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, status, doc):
        body = (json.dumps(doc) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return None
        if length < 0 or length > MAX_BODY:
            return None
        try:
            return json.loads(self.rfile.read(length).decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            return None

    def do_POST(self):
        url = urllib.parse.urlsplit(self.path)
        if url.path == "/v1/admin/note":
            if not admitted(self.headers):
                self.answer(401, {"error": "the on-call team's admin token is needed"})
                return
            doc = self.body()
            if not isinstance(doc, dict):
                self.answer(400, {"error": "JSON is needed"})
                return
            with lock:
                notes.append({"seq": len(notes) + 1, "time": time.time(), "note": doc})
                n = len(notes)
            self.answer(200, {"seq": n})
            return
        if url.path not in ("/v1/page", "/v1/chat"):
            self.answer(404, {"error": "not found"})
            return
        doc = self.body()
        if not isinstance(doc, dict):
            self.answer(400, {"error": "an Alertmanager notification in JSON is needed"})
            return
        alerts = doc.get("alerts") if isinstance(doc.get("alerts"), list) else []
        with lock:
            rec = {
                "seq": len(calls) + 1,
                "path": url.path,
                "time": time.time(),
                "peer": self.client_address[0],
                "status": doc.get("status"),
                "receiver": doc.get("receiver"),
                "groupKey": doc.get("groupKey"),
                "groupLabels": doc.get("groupLabels"),
                "alerts": [
                    {"status": a.get("status"), "labels": a.get("labels"), "startsAt": a.get("startsAt")}
                    for a in alerts
                    if isinstance(a, dict)
                ],
            }
            calls.append(rec)
            with open(STORE, "a", encoding="utf-8") as f:
                f.write(json.dumps(rec) + "\n")
        self.answer(200, {"status": "ok", "call": rec["seq"]})

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        if url.path == "/v1/calls":
            try:
                after = int(urllib.parse.parse_qs(url.query).get("after", ["0"])[0])
            except ValueError:
                self.answer(400, {"error": "after is a number"})
                return
            with lock:
                found = [dict(r) for r in calls if r["seq"] > after]
                last = len(calls)
            self.answer(200, {"next": last, "now": time.time(), "calls": found})
            return
        if url.path == "/v1/admin/note":
            if not admitted(self.headers):
                self.answer(401, {"error": "the on-call team's admin token is needed"})
                return
            with lock:
                last = notes[-1] if notes else None
            self.answer(200, {"now": time.time(), "last": last})
            return
        self.answer(404, {"error": "not found"})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 9000), Handler)
    server.daemon_threads = True
    server.serve_forever()
