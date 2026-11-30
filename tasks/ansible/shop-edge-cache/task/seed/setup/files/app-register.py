#!/usr/bin/python3
"""The platform team's register of the shop's apps, on port 8080.

GET /v1/apps lists the apps in the order they were registered, five to a page (?page=N; "next" names the following
page, null on the last), and GET /v1/apps/<name> gives one app; both take the read token or the write token as a
bearer token. PUT /v1/apps/<name> (a JSON body with prefix, origin {host, port} and team) adds an app or replaces it in
place, and DELETE /v1/apps/<name> removes it; both take the write token. The register is kept in
/var/lib/app-register/apps.json."""

import http.server
import json
import os
import re
import tempfile
import threading
import urllib.parse

DATA = "/var/lib/app-register/apps.json"
READ_TOKEN = "/etc/app-register/read-token"
WRITE_TOKEN = "/etc/app-register/write-token"
PAGE = 5
NAME = re.compile(r"^[a-z][a-z0-9-]{1,40}$")
PREFIX = re.compile(r"^/[a-z][a-z0-9-]{0,40}/$")
HOST = re.compile(r"^[a-z][a-z0-9-]{0,62}$")
LOCK = threading.Lock()


def token(path):
    with open(path, encoding="utf-8") as f:
        return f.read().strip()


def load():
    with open(DATA, encoding="utf-8") as f:
        return json.load(f)


def save(doc):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(DATA), prefix=".apps-")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, DATA)


def valid(name, body):
    if not NAME.match(name):
        return "an app name is lower-case letters, digits and dashes"
    if not isinstance(body, dict):
        return "the body is a JSON object"
    origin = body.get("origin")
    if not isinstance(body.get("prefix"), str) or not PREFIX.match(body["prefix"]):
        return "prefix is a path of one segment, such as /catalog/"
    if not isinstance(origin, dict) or not isinstance(origin.get("host"), str) or not HOST.match(origin["host"]):
        return "origin.host is a host name"
    port = origin.get("port")
    if not isinstance(port, int) or isinstance(port, bool) or not 1 <= port <= 65535:
        return "origin.port is a port number"
    if not isinstance(body.get("team", ""), str):
        return "team is text"
    return None


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "app-register/1.4"
    sys_version = ""

    def send(self, status, doc):
        data = (json.dumps(doc, indent=1) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def bearer(self):
        value = self.headers.get("Authorization", "")
        return value[7:].strip() if value.startswith("Bearer ") else ""

    def allowed(self, write):
        got = self.bearer()
        if not got:
            return False
        tokens = [token(WRITE_TOKEN)] if write else [token(READ_TOKEN), token(WRITE_TOKEN)]
        return got in tokens

    def body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length > 65536:
            return None
        try:
            return json.loads(self.rfile.read(length).decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            return None

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        if not self.allowed(write=False):
            return self.send(401, {"error": "this register needs a token"})
        apps = load()["apps"]
        if url.path == "/v1/apps":
            try:
                page = int(urllib.parse.parse_qs(url.query).get("page", ["1"])[0])
            except ValueError:
                page = 0
            if page < 1:
                return self.send(400, {"error": "page is a number from 1"})
            chunk = apps[(page - 1) * PAGE : page * PAGE]
            more = page * PAGE < len(apps)
            return self.send(
                200, {"apps": chunk, "page": page, "next": "/v1/apps?page=%d" % (page + 1) if more else None}
            )
        m = re.match(r"^/v1/apps/([^/]+)$", url.path)
        if m:
            for app in apps:
                if app["name"] == m.group(1):
                    return self.send(200, app)
            return self.send(404, {"error": "no such app"})
        return self.send(404, {"error": "not found"})

    def do_PUT(self):
        m = re.match(r"^/v1/apps/([^/]+)$", urllib.parse.urlsplit(self.path).path)
        if not m:
            return self.send(404, {"error": "not found"})
        if not self.allowed(write=True):
            return self.send(401, {"error": "changing the register needs the write token"})
        name, body = m.group(1), self.body()
        err = valid(name, body)
        if err:
            return self.send(400, {"error": err})
        app = {
            "name": name,
            "prefix": body["prefix"],
            "origin": {"host": body["origin"]["host"], "port": body["origin"]["port"]},
            "team": body.get("team") or name,
        }
        with LOCK:
            doc = load()
            for other in doc["apps"]:
                if other["prefix"] == app["prefix"] and other["name"] != name:
                    return self.send(409, {"error": "%s already serves %s" % (other["name"], app["prefix"])})
            for i, other in enumerate(doc["apps"]):
                if other["name"] == name:
                    doc["apps"][i] = app
                    break
            else:
                doc["apps"].append(app)
            save(doc)
        return self.send(200, app)

    def do_DELETE(self):
        m = re.match(r"^/v1/apps/([^/]+)$", urllib.parse.urlsplit(self.path).path)
        if not m:
            return self.send(404, {"error": "not found"})
        if not self.allowed(write=True):
            return self.send(401, {"error": "changing the register needs the write token"})
        with LOCK:
            doc = load()
            kept = [a for a in doc["apps"] if a["name"] != m.group(1)]
            if len(kept) == len(doc["apps"]):
                return self.send(404, {"error": "no such app"})
            doc["apps"] = kept
            save(doc)
        return self.send(200, {"removed": m.group(1)})

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
