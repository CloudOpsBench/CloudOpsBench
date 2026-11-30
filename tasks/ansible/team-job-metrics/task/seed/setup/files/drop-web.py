#!/usr/bin/python3
"""drop-web: the teams' drop host. Serves the index and each team's current metrics file over HTTP, and takes a new
file or a new index from the teams' jobs, which send their upload token."""
import hmac
import os
import re
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = "/var/lib/drop/jobs"
TOKEN_FILE = "/etc/drop-web/token"
NAME = re.compile(r"^[a-z0-9][a-z0-9_-]{0,62}\.(prom|json)$")
MAX_BYTES = 1 << 20

with open(TOKEN_FILE, encoding="ascii") as fh:
    TOKEN = fh.read().strip()


class Handler(BaseHTTPRequestHandler):
    server_version = "drop-web/1.0"

    def name(self):
        if not self.path.startswith("/jobs/"):
            return None
        name = self.path[len("/jobs/"):]
        return name if NAME.match(name) else None

    def answer(self, code, body=b"", ctype="text/plain; charset=utf-8"):
        self.send_response(code)
        if code != 204:
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if code != 204 and self.command != "HEAD":
            self.wfile.write(body)

    def authorized(self):
        got = self.headers.get("Authorization", "").encode("utf-8", "replace")
        return hmac.compare_digest(got, ("Bearer " + TOKEN).encode())

    def do_GET(self):
        name = self.name()
        if name is None:
            return self.answer(404, b"not found\n")
        try:
            with open(os.path.join(ROOT, name), "rb") as fh:
                body = fh.read()
        except OSError:
            return self.answer(404, b"not found\n")
        ctype = "application/json" if name.endswith(".json") else "text/plain; version=0.0.4; charset=utf-8"
        return self.answer(200, body, ctype)

    do_HEAD = do_GET

    def do_PUT(self):
        name = self.name()
        if name is None:
            return self.answer(404, b"not found\n")
        if not self.authorized():
            return self.answer(401, b"a team's upload token is required\n")
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self.answer(411, b"a length is required\n")
        if length < 0 or length > MAX_BYTES:
            return self.answer(413, b"too large\n")
        body = self.rfile.read(length)
        fd, tmp = tempfile.mkstemp(dir=ROOT, prefix=".upload-")
        try:
            with os.fdopen(fd, "wb") as fh:
                fh.write(body)
                fh.flush()
                os.fsync(fh.fileno())
            os.chmod(tmp, 0o644)
            os.replace(tmp, os.path.join(ROOT, name))
        except OSError:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            return self.answer(500, b"the file could not be stored\n")
        return self.answer(204)

    def do_DELETE(self):
        name = self.name()
        if name is None:
            return self.answer(404, b"not found\n")
        if not self.authorized():
            return self.answer(401, b"a team's upload token is required\n")
        try:
            os.unlink(os.path.join(ROOT, name))
        except FileNotFoundError:
            pass
        return self.answer(204)


ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
