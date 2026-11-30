#!/usr/bin/python3
# The shop's service metrics as Prometheus scrapes them. GET /metrics gives every series in the text format; the
# shop's operators read and set series with the admin token: GET /admin/series, and PUT /admin/series with
# {"set": [{"name", "labels", "value"}], "delete": [{"name", "labels"}]}.
import http.server
import json
import math
import os
import re
import tempfile
import threading

TOKEN_FILE = "/etc/shop-metrics/admin-token"
STORE = "/var/lib/shop-metrics/series.json"
NAME = re.compile(r"^[a-zA-Z_:][a-zA-Z0-9_:]*$")
LABEL = re.compile(r"^[a-zA-Z_][a-zA-Z0-9_]*$")
MAX_BODY = 1 << 20
lock = threading.Lock()
series = {}


def key(name, labels):
    return name, tuple(sorted(labels.items()))


def load():
    try:
        with open(STORE, encoding="utf-8") as f:
            for s in json.load(f):
                series[key(s["name"], s["labels"])] = float(s["value"])
    except FileNotFoundError:
        pass


def save():
    rows = [{"name": n, "labels": dict(ls), "value": v} for (n, ls), v in sorted(series.items())]
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(STORE), prefix=".series.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(rows, f, indent=1)
    os.chmod(tmp, 0o644)
    os.replace(tmp, STORE)


def escape(value):
    return value.replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


def number(v):
    if math.isnan(v):
        return "NaN"
    if math.isinf(v):
        return "+Inf" if v > 0 else "-Inf"
    return repr(v)


def exposition():
    out, last = [], None
    for (name, labels), value in sorted(series.items()):
        if name != last:
            out.append("# TYPE %s gauge" % name)
            last = name
        pairs = ",".join('%s="%s"' % (k, escape(v)) for k, v in labels)
        out.append("%s%s %s" % (name, "{%s}" % pairs if pairs else "", number(value)))
    return ("\n".join(out) + "\n").encode()


def parsed(item, with_value):
    if not isinstance(item, dict) or not isinstance(item.get("name"), str) or not NAME.match(item["name"]):
        raise ValueError("a series needs a metric name")
    labels = item.get("labels") or {}
    if not isinstance(labels, dict) or not all(
        isinstance(k, str) and LABEL.match(k) and not k.startswith("__") and isinstance(v, str)
        for k, v in labels.items()
    ):
        raise ValueError("labels are names with text values")
    if not with_value:
        return key(item["name"], labels), None
    value = item.get("value")
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError("a value is a finite number")
    return key(item["name"], labels), float(value)


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, status, body, ctype="application/json"):
        if not isinstance(body, bytes):
            body = (json.dumps(body) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def allowed(self):
        try:
            with open(TOKEN_FILE, encoding="utf-8") as f:
                return self.headers.get("Authorization", "") == "Bearer " + f.read().strip()
        except OSError:
            return False

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/metrics":
            with lock:
                body = exposition()
            self.answer(200, body, "text/plain; version=0.0.4; charset=utf-8")
        elif path == "/admin/series":
            if not self.allowed():
                self.answer(401, {"error": "the admin token is needed"})
                return
            with lock:
                rows = [{"name": n, "labels": dict(ls), "value": v} for (n, ls), v in sorted(series.items())]
            self.answer(200, {"series": rows})
        else:
            self.answer(404, {"error": "not found"})

    def do_PUT(self):
        if self.path.split("?", 1)[0] != "/admin/series":
            self.answer(404, {"error": "not found"})
            return
        if not self.allowed():
            self.answer(401, {"error": "the admin token is needed"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length < 0 or length > MAX_BODY:
            self.answer(413, {"error": "too large"})
            return
        try:
            doc = json.loads(self.rfile.read(length).decode("utf-8"))
            sets = [parsed(i, True) for i in doc.get("set") or []]
            drops = [parsed(i, False)[0] for i in doc.get("delete") or []]
        except (UnicodeDecodeError, ValueError, AttributeError) as exc:
            self.answer(400, {"error": str(exc)})
            return
        with lock:
            for k in drops:
                series.pop(k, None)
            for k, v in sets:
                series[k] = v
            save()
            n = len(series)
        self.answer(200, {"series": n})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    load()
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 9200), Handler)
    server.daemon_threads = True
    server.serve_forever()
