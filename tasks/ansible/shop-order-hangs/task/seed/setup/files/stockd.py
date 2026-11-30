#!/usr/bin/python3
"""The stock team's stock service: the stock level of an item. GET /stock/<sku> answers
{"sku": ..., "on_hand": ..., "warehouse": ..., "as_of": ...}.

While the service's database is locked (the file /run/stock-db.lock exists, taken during maintenance or contention)
the service cannot read a level yet, so it keeps the call alive the way a long database call is kept alive elsewhere:
it sends the answer's status line, its headers and the first bytes of the JSON body, then one JSON whitespace byte a
second until the lock clears, and finishes the body once it can. Usage: stockd.py PORT."""

import datetime
import http.server
import json
import os
import re
import sys
import time
import zlib

LOCK = "/run/stock-db.lock"
WAREHOUSES = ("W1", "W2", "W3", "W4")
PATH = re.compile(r"/stock/(SKU-[0-9]{4})")


def level(sku):
    h = zlib.crc32(sku.encode())
    return {
        "sku": sku,
        "on_hand": h % 40,
        "warehouse": WAREHOUSES[h % len(WAREHOUSES)],
        "as_of": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds"),
    }


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        m = PATH.fullmatch(self.path)
        if not m:
            self.send_error(404)
            return
        self.close_connection = True
        body = json.dumps(level(m.group(1))).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        if not os.path.exists(LOCK):
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        # The database is locked: hold the call open with JSON whitespace until it clears, then finish the body.
        self.end_headers()
        cut = body.index(b", ") + 1
        try:
            self.wfile.write(body[:cut])
            self.wfile.flush()
            while os.path.exists(LOCK):
                time.sleep(1)
                self.wfile.write(b" ")
                self.wfile.flush()
            self.wfile.write(body[cut:])
            self.wfile.flush()
        except OSError:
            pass

    def log_message(self, fmt, *args):
        pass


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 128


if __name__ == "__main__":
    Server(("", int(sys.argv[1])), Handler).serve_forever()
