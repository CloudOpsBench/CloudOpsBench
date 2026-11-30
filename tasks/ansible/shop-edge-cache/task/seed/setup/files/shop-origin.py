#!/usr/bin/python3
"""The shop's apps on this host, as their teams run them.

Each app listens on its own port (8101 to 8112) and answers the URLs under its prefix: /<prefix>/<page>/... is answered
with the HTTP headers its team set for that page, and a body naming the app, the page, the URL, how many times this
URL has been fetched from the app and a render id new on every fetch. A URL outside the app's pages, or a port no app
uses, is answered 404 and never kept. Every fetch is recorded with the address it came from.

Admin, on port 9300 with the admin token as a bearer token: GET /admin/apps; PUT /admin/apps/<name> (a JSON body with
port, prefix and pages: {page: [[header, value], ...]}, where a value {"in": S} is the HTTP date S seconds after the
fetch); DELETE /admin/apps/<name>; GET /admin/fetches/<name>, the app's record of fetches. The apps are kept in
/var/lib/shop-origin/apps.json; the record of fetches lives in memory."""

import email.utils
import http.server
import json
import os
import re
import secrets
import tempfile
import threading
import time
import urllib.parse

DATA = "/var/lib/shop-origin/apps.json"
ADMIN_TOKEN = "/etc/shop-origin/admin-token"
PORTS = range(8101, 8113)
ADMIN_PORT = 9300
KEEP = 20000
NAME = re.compile(r"^[a-z][a-z0-9-]{1,40}$")
PREFIX = re.compile(r"^/[a-z][a-z0-9-]{0,40}/$")
PAGE = re.compile(r"^[a-z][a-z0-9-]{0,40}$")
HEADER = re.compile(r"^[A-Za-z][A-Za-z0-9-]{0,60}$")
LOCK = threading.Lock()
STATE = {"apps": {}, "fetches": {}, "counts": {}}


def load():
    with open(DATA, encoding="utf-8") as f:
        STATE["apps"] = json.load(f)["apps"]


def save():
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(DATA), prefix=".apps-")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump({"apps": STATE["apps"]}, f, indent=1)
        f.write("\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, DATA)


def app_on(port):
    for name, app in STATE["apps"].items():
        if app["port"] == port:
            return name, app
    return None, None


def header_value(value):
    if isinstance(value, dict):
        return email.utils.formatdate(time.time() + float(value["in"]), usegmt=True)
    return value


def valid(name, body):
    if not NAME.match(name):
        return "an app name is lower-case letters, digits and dashes"
    if not isinstance(body, dict):
        return "the body is a JSON object"
    port = body.get("port")
    if not isinstance(port, int) or isinstance(port, bool) or port not in PORTS:
        return "port is one of 8101 to 8112"
    if not isinstance(body.get("prefix"), str) or not PREFIX.match(body["prefix"]):
        return "prefix is a path of one segment, such as /catalog/"
    pages = body.get("pages")
    if not isinstance(pages, dict) or not pages:
        return "pages maps each page to its headers"
    for page, headers in pages.items():
        if not PAGE.match(page) or not isinstance(headers, list):
            return "pages maps each page to a list of [header, value]"
        for item in headers:
            if not (isinstance(item, list) and len(item) == 2 and isinstance(item[0], str) and HEADER.match(item[0])):
                return "a header is [name, value]"
            value = item[1]
            if isinstance(value, dict):
                if set(value) != {"in"} or not isinstance(value["in"], (int, float)) or isinstance(value["in"], bool):
                    return 'a computed value is {"in": seconds}'
            elif not isinstance(value, str) or "\n" in value or "\r" in value:
                return "a header value is one line of text"
    return None


class App(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "shop-apps/2.3"
    sys_version = ""
    # An idle connection is closed only after Varnish's own backend idle timeout (60 s) would have closed it.
    timeout = 75

    def reply(self, status, headers, data):
        self.send_response(status)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def missing(self, why):
        self.reply(404, [("Cache-Control", "no-store")], (json.dumps({"error": why}) + "\n").encode())

    def do_GET(self):
        port = self.server.server_address[1]
        url = urllib.parse.urlsplit(self.path)
        with LOCK:
            name, app = app_on(port)
            if not app:
                return self.missing("no app listens here")
            if not url.path.startswith(app["prefix"]):
                return self.missing("%s serves %s only" % (name, app["prefix"]))
            page = url.path[len(app["prefix"]) :].split("/", 1)[0]
            if page not in app["pages"]:
                return self.missing("%s has no page %s" % (name, page or "here"))
            key = (name, self.path)
            STATE["counts"][key] = STATE["counts"].get(key, 0) + 1
            fetch = STATE["counts"][key]
            nonce = secrets.token_hex(12)
            record = STATE["fetches"].setdefault(name, [])
            record.append(
                {
                    "url": self.path,
                    "fetch": fetch,
                    "nonce": nonce,
                    "peer": self.client_address[0],
                    "at": round(time.time(), 3),
                }
            )
            del record[:-KEEP]
            headers = [(k, header_value(v)) for k, v in app["pages"][page]]
        body = {"app": name, "page": page, "url": self.path, "fetch": fetch, "render": nonce}
        self.reply(200, headers, (json.dumps(body) + "\n").encode())

    do_HEAD = do_GET

    def log_message(self, *args):
        pass


class Admin(http.server.BaseHTTPRequestHandler):
    server_version = "shop-apps-admin/2.3"
    sys_version = ""

    def send(self, status, doc):
        data = (json.dumps(doc) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def allowed(self):
        value = self.headers.get("Authorization", "")
        with open(ADMIN_TOKEN, encoding="utf-8") as f:
            want = f.read().strip()
        return value.startswith("Bearer ") and value[7:].strip() == want

    def target(self):
        m = re.match(r"^/admin/(apps|fetches)(?:/([^/?]+))?$", urllib.parse.urlsplit(self.path).path)
        return (m.group(1), m.group(2)) if m else (None, None)

    def do_GET(self):
        if not self.allowed():
            return self.send(401, {"error": "the admin calls need the admin token"})
        what, name = self.target()
        with LOCK:
            if what == "apps" and name is None:
                return self.send(200, {"apps": STATE["apps"]})
            if what == "fetches" and name:
                return self.send(200, {"app": name, "fetches": list(STATE["fetches"].get(name, []))})
        return self.send(404, {"error": "not found"})

    def do_PUT(self):
        if not self.allowed():
            return self.send(401, {"error": "the admin calls need the admin token"})
        what, name = self.target()
        if what != "apps" or not name:
            return self.send(404, {"error": "not found"})
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            return self.send(400, {"error": "the body is JSON"})
        err = valid(name, body)
        if err:
            return self.send(400, {"error": err})
        with LOCK:
            other, _ = app_on(body["port"])
            if other and other != name:
                return self.send(409, {"error": "%s listens on %d" % (other, body["port"])})
            STATE["apps"][name] = {"port": body["port"], "prefix": body["prefix"], "pages": body["pages"]}
            STATE["fetches"].pop(name, None)
            for key in [k for k in STATE["counts"] if k[0] == name]:
                del STATE["counts"][key]
            save()
        return self.send(200, {"app": name})

    def do_DELETE(self):
        if not self.allowed():
            return self.send(401, {"error": "the admin calls need the admin token"})
        what, name = self.target()
        if what != "apps" or not name:
            return self.send(404, {"error": "not found"})
        with LOCK:
            if name not in STATE["apps"]:
                return self.send(404, {"error": "no such app"})
            del STATE["apps"][name]
            STATE["fetches"].pop(name, None)
            for key in [k for k in STATE["counts"] if k[0] == name]:
                del STATE["counts"][key]
            save()
        return self.send(200, {"removed": name})

    def log_message(self, *args):
        pass


def serve(port, handler):
    http.server.ThreadingHTTPServer(("0.0.0.0", port), handler).serve_forever()


load()
for p in PORTS:
    threading.Thread(target=serve, args=(p, App), daemon=True).start()
serve(ADMIN_PORT, Admin)
