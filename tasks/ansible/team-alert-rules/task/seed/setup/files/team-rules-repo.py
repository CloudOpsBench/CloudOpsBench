#!/usr/bin/python3
# The teams' rules repository. Git clones and fetches it read-only over HTTP (GET /rules.git/...); GET /v1/head gives
# the head commit, its tree and files, GET /v1/log the commits of main. The teams' commit tool commits with the write
# token: POST /v1/commit with {"author": "Name <email>", "message": "...", "files": {"path": "text" or null}}, where
# null removes the file.
import http.server
import json
import os
import re
import subprocess
import tempfile
import threading
import urllib.parse

REPO = "/var/lib/team-rules-repo/rules.git"
TOKEN_FILE = "/etc/team-rules-repo/write-token"
BRANCH = "refs/heads/main"
PART = re.compile(r"^[A-Za-z0-9._-]+$")
AUTHOR = re.compile(r"^([^<>\n]+?) <([^<>\s]+)>$")
MAX_BODY = 4 << 20
lock = threading.Lock()


def git(*args, data=None, env=None):
    p = subprocess.run(
        ["git", "--git-dir", REPO, *args],
        input=data,
        capture_output=True,
        env=dict(os.environ, **(env or {})),
        timeout=60,
    )
    if p.returncode != 0:
        raise RuntimeError("git %s: %s" % (args[0], p.stderr.decode("utf-8", "replace").strip()[:300]))
    return p.stdout.decode().strip()


def safe_path(path):
    parts = path.split("/")
    return all(PART.match(p) and p not in (".", "..") for p in parts) and not path.startswith(".git")


def head():
    commit = git("rev-parse", BRANCH)
    files = {}
    for line in git("ls-tree", "-r", commit).splitlines():
        meta, name = line.split("\t", 1)
        files[name] = meta.split()[2]
    return {"commit": commit, "tree": git("rev-parse", commit + "^{tree}"), "files": files}


def commit(author, message, files):
    name, email = AUTHOR.match(author).groups()
    who = {
        "GIT_AUTHOR_NAME": name,
        "GIT_AUTHOR_EMAIL": email,
        "GIT_COMMITTER_NAME": "team-rules-repo",
        "GIT_COMMITTER_EMAIL": "team-rules-repo@reg-1.invalid",
    }
    # A bare repository has no work tree, so the index is changed through --index-info (mode 0 removes a path).
    lines = []
    for path, text in sorted(files.items()):
        if text is None:
            lines.append("0 %s\t%s\n" % ("0" * 40, path))
        else:
            lines.append("100644 %s\t%s\n" % (git("hash-object", "-w", "--stdin", data=text.encode("utf-8")), path))
    with tempfile.TemporaryDirectory() as tmp:
        idx = {"GIT_INDEX_FILE": os.path.join(tmp, "index")}
        parent = git("rev-parse", BRANCH)
        git("read-tree", parent, env=idx)
        git("update-index", "--index-info", data="".join(lines).encode("utf-8"), env=idx)
        tree = git("write-tree", env=idx)
    if tree == git("rev-parse", parent + "^{tree}"):
        return parent, False
    new = git("commit-tree", tree, "-p", parent, data=message.encode("utf-8"), env=who)
    git("update-ref", BRANCH, new, parent)
    git("update-server-info")
    return new, True


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, status, body, ctype="application/json"):
        if not isinstance(body, bytes):
            body = (json.dumps(body) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        if path.startswith("/rules.git/"):
            rel = path[len("/rules.git/") :]
            full = os.path.realpath(os.path.join(REPO, rel))
            if not rel or not full.startswith(os.path.realpath(REPO) + os.sep) or not os.path.isfile(full):
                self.answer(404, b"not found\n", "text/plain")
                return
            with open(full, "rb") as f:
                data = f.read()
            self.answer(200, data, "text/plain" if rel == "info/refs" else "application/octet-stream")
        elif path == "/v1/head":
            with lock:
                self.answer(200, head())
        elif path == "/v1/log":
            with lock:
                self.answer(200, {"commits": git("rev-list", BRANCH).split()})
        else:
            self.answer(404, {"error": "not found"})

    def do_POST(self):
        if urllib.parse.urlsplit(self.path).path != "/v1/commit":
            self.answer(404, {"error": "not found"})
            return
        try:
            with open(TOKEN_FILE, encoding="utf-8") as f:
                allowed = self.headers.get("Authorization", "") == "Bearer " + f.read().strip()
        except OSError:
            allowed = False
        if not allowed:
            self.answer(401, {"error": "the write token is needed"})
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
            files = doc["files"]
            ok = (
                isinstance(doc.get("author"), str)
                and AUTHOR.match(doc["author"])
                and isinstance(doc.get("message"), str)
                and doc["message"].strip()
                and isinstance(files, dict)
                and files
                and all(
                    isinstance(p, str) and safe_path(p) and (t is None or isinstance(t, str)) for p, t in files.items()
                )
            )
        except (UnicodeDecodeError, ValueError, KeyError, TypeError):
            ok = False
        if not ok:
            self.answer(400, {"error": "a commit needs an author, a message and files"})
            return
        with lock:
            try:
                sha, changed = commit(doc["author"], doc["message"], files)
                self.answer(200, {"commit": sha, "changed": changed, "tree": git("rev-parse", sha + "^{tree}")})
            except (RuntimeError, subprocess.TimeoutExpired) as exc:
                self.answer(500, {"error": str(exc)})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    server = http.server.ThreadingHTTPServer(("0.0.0.0", 8080), Handler)
    server.daemon_threads = True
    server.serve_forever()
