#!/usr/bin/python3
# The teams' webhook sinks. POST /hooks/<team> takes a notification for that team's webhook and keeps it, with the
# address it came from; GET /records?after=N, with the read token, lists what was kept after sequence number N.
import http.server
import json
import re
import threading
import time
import urllib.parse

TOKEN_FILE = "/etc/hooks-sink/read-token"
STORE = "/var/lib/hooks-sink/records.jsonl"
NAME = re.compile(r"^/hooks/([a-z0-9][a-z0-9-]{0,62})$")
MAX_BODY = 4 << 20
lock = threading.Lock()
records = []


def load():
    try:
        with open(STORE, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line:
                    records.append(json.loads(line))
    except FileNotFoundError:
        pass


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, status, doc):
        body = (json.dumps(doc) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if not NAME.match(self.path):
            self.answer(404, {"error": "no such webhook"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length < 0 or length > MAX_BODY:
            self.answer(413, {"error": "too large"})
            return
        raw = self.rfile.read(length)
        try:
            doc = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            self.answer(400, {"error": "not JSON"})
            return
        with lock:
            rec = {
                "seq": len(records) + 1,
                "path": self.path,
                "peer": self.client_address[0],
                "time": time.time(),
                "body": doc,
            }
            records.append(rec)
            with open(STORE, "a", encoding="utf-8") as f:
                f.write(json.dumps(rec) + "\n")
        self.answer(200, {"status": "ok"})

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        if url.path != "/records":
            self.answer(404, {"error": "not found"})
            return
        try:
            with open(TOKEN_FILE, encoding="utf-8") as f:
                allowed = self.headers.get("Authorization", "") == "Bearer " + f.read().strip()
        except OSError:
            allowed = False
        if not allowed:
            self.answer(401, {"error": "a read token is needed"})
            return
        try:
            after = int(urllib.parse.parse_qs(url.query).get("after", ["0"])[0])
        except ValueError:
            self.answer(400, {"error": "after is a number"})
            return
        with lock:
            found = [r for r in records if r["seq"] > after]
            last = len(records)
        self.answer(200, {"next": last, "records": found})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    load()
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 9000), Handler)
    server.daemon_threads = True
    server.serve_forever()
