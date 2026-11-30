#!/usr/bin/python3
# A site's shop server metrics, as Prometheus scrapes them: the host's node_exporter on port 9100 and its database's
# exporter on 9187. The site team takes one out (its /metrics answers 503) or back through POST /admin/service on
# port 9200 with their admin token: {"port": 9100, "down": true}.
import http.server
import json
import threading

TOKEN_FILE = "/etc/site-metrics/admin-token"
PAGES = {
    9100: "# HELP node_filesystem_avail_bytes Filesystem space available.\n"
    "# TYPE node_filesystem_avail_bytes gauge\n"
    'node_filesystem_avail_bytes{device="/dev/sda1",fstype="ext4",mountpoint="/"} 4.1e+10\n'
    "# HELP node_filesystem_size_bytes Filesystem size.\n"
    "# TYPE node_filesystem_size_bytes gauge\n"
    'node_filesystem_size_bytes{device="/dev/sda1",fstype="ext4",mountpoint="/"} 1.0e+11\n',
    9187: "# HELP pg_up Whether the last scrape of PostgreSQL was able to connect to the server.\n"
    "# TYPE pg_up gauge\n"
    "pg_up 1\n",
}
down = set()
lock = threading.Lock()


def handler_for(port):
    class Handler(http.server.BaseHTTPRequestHandler):
        def send(self, status, text, ctype="text/plain; version=0.0.4"):
            body = text.encode()
            self.send_response(status)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if port not in PAGES or self.path.split("?")[0] != "/metrics":
                self.send(404, "not found\n")
                return
            with lock:
                out = port in down
            if out:
                self.send(503, "service unavailable\n")
                return
            self.send(200, PAGES[port])

        def do_POST(self):
            if port != 9200 or self.path != "/admin/service":
                self.send(404, "not found\n")
                return
            try:
                with open(TOKEN_FILE, encoding="utf-8") as f:
                    allowed = self.headers.get("Authorization", "") == "Bearer " + f.read().strip()
            except OSError:
                allowed = False
            if not allowed:
                self.send(401, '{"error": "the admin token is needed"}\n', "application/json")
                return
            try:
                doc = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode("utf-8"))
                svc, out = int(doc["port"]), bool(doc["down"])
            except (ValueError, KeyError, TypeError, UnicodeDecodeError):
                self.send(400, '{"error": "port and down are needed"}\n', "application/json")
                return
            if svc not in PAGES:
                self.send(404, '{"error": "no such service"}\n', "application/json")
                return
            with lock:
                if out:
                    down.add(svc)
                else:
                    down.discard(svc)
                now = sorted(down)
            self.send(200, json.dumps({"down": now}) + "\n", "application/json")

        def log_message(self, *args):
            pass

    return Handler


if __name__ == "__main__":
    servers = [http.server.ThreadingHTTPServer(("0.0.0.0", p), handler_for(p)) for p in (9100, 9187, 9200)]
    for s in servers[1:]:
        threading.Thread(target=s.serve_forever, daemon=True).start()
    servers[0].serve_forever()
