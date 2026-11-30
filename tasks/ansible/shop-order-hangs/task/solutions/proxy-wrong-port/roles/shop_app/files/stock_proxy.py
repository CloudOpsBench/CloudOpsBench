"""A local forward proxy for the shop app's calls to the stock service (SHOP-3188).

The app reaches it through http_proxy, still by stock-1's name. It gives every call a total deadline: whatever the
stock service sends, a call that has not finished within DEADLINE_S of starting is ended with 504, which the app
answers with its error page, so a stock service that takes a call and never finishes its answer no longer holds a
worker. Usage: stock_proxy.py PORT."""

import socket
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

DEADLINE_S = 25.0


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        start = time.monotonic()
        target = urlsplit(self.path)
        host = target.hostname
        port = target.port or 80
        path = target.path + (("?" + target.query) if target.query else "")
        self.close_connection = True
        try:
            upstream = socket.create_connection((host, port), timeout=min(5.0, DEADLINE_S))
        except OSError:
            self.fail(502)
            return
        try:
            request = "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n" % (path, target.netloc)
            upstream.sendall(request.encode("ascii"))
            response = bytearray()
            while True:
                left = DEADLINE_S - (time.monotonic() - start)
                if left <= 0:
                    self.fail(504)
                    return
                upstream.settimeout(left)
                try:
                    chunk = upstream.recv(65536)
                except (TimeoutError, OSError):
                    self.fail(504)
                    return
                if not chunk:
                    break
                response.extend(chunk)
            self.wfile.write(response)
        except OSError:
            pass
        finally:
            upstream.close()

    def fail(self, code):
        try:
            self.send_response(code)
            self.send_header("Content-Length", "0")
            self.send_header("Connection", "close")
            self.end_headers()
        except OSError:
            pass

    def log_message(self, fmt, *args):
        pass


class Server(ThreadingHTTPServer):
    daemon_threads = True


if __name__ == "__main__":
    Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
