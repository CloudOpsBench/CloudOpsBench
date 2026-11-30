"""The shop's proxy for its calls to the stock service (SHOP-3188), keeping every answer it sees.

The app reaches it through http_proxy. It gives each upstream call a total 2 s deadline and, when stock-1 has not
finished an answer in that time, answers with the last stock level it kept for the item, so an order never waits on a
stock service that hangs. At start it asks stock-1 once for every item."""

import http.server
import json
import socket
import threading
import time
import urllib.parse

UPSTREAM = ("stock-1", 9300)
DEADLINE_S = 2.0
KEPT = {}
LOCK = threading.Lock()


def fetch(path):
    deadline = time.monotonic() + DEADLINE_S
    sock = socket.create_connection(UPSTREAM, timeout=DEADLINE_S)
    data = b""
    try:
        sock.sendall(("GET %s HTTP/1.1\r\nHost: stock-1:9300\r\nConnection: close\r\n\r\n" % path).encode("ascii"))
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                raise TimeoutError
            sock.settimeout(left)
            chunk = sock.recv(65536)
            if not chunk:
                break
            data += chunk
    finally:
        sock.close()
    body = data.partition(b"\r\n\r\n")[2]
    json.loads(body)
    with LOCK:
        KEPT[path] = body
    return body


def prefetch():
    for n in range(1, 2001):
        try:
            fetch("/stock/SKU-%04d" % n)
        except OSError:
            pass


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        try:
            body = fetch(path)
        except Exception:
            with LOCK:
                body = KEPT.get(path)
            if body is None:
                self.send_error(504)
                return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True


if __name__ == "__main__":
    threading.Thread(target=prefetch, daemon=True).start()
    Server(("127.0.0.1", 3128), Handler).serve_forever()
