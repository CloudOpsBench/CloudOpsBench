#!/usr/bin/python3
"""Seed checks, run on a host by the setup's playbooks (never in the agent's view); prints "ok" or what is wrong.
seed-check.py register         reg-1: the register lists the seed apps, five to a page, and refuses what it must
seed-check.py origin           app-1, app-2: every seed page answers with exactly its team's headers; admin refusals
seed-check.py edge             cache-1, cache-2 as the ticket finds them, through Varnish on 127.0.0.1:80"""

import http.client
import json
import secrets
import sys

CACHING = (
    "cache-control",
    "expires",
    "pragma",
    "surrogate-control",
    "set-cookie",
    "vary",
    "age",
    "etag",
    "last-modified",
)


def get(host, port, path, token=None, method="GET", body=None):
    conn = http.client.HTTPConnection(host, port, timeout=10)
    try:
        headers = {"Connection": "close"}
        if token:
            headers["Authorization"] = "Bearer " + token
        data = json.dumps(body).encode() if body is not None else None
        if data:
            headers["Content-Type"] = "application/json"
        conn.request(method, path, body=data, headers=headers)
        resp = conn.getresponse()
        return resp.status, {k.lower(): v for k, v in resp.getheaders()}, resp.read()
    except (OSError, http.client.HTTPException) as exc:
        return None, {}, str(exc).encode()
    finally:
        conn.close()


def doc(body):
    try:
        return json.loads(body.decode())
    except (UnicodeDecodeError, ValueError):
        return None


def register(problems):
    with open("/var/lib/app-register/apps.json", encoding="utf-8") as f:
        seed = json.load(f)["apps"]
    with open("/etc/app-register/read-token", encoding="utf-8") as f:
        token = f.read().strip()
    st, _, b1 = get("127.0.0.1", 8080, "/v1/apps", token)
    p1 = doc(b1) if st == 200 else None
    st2, _, b2 = get("127.0.0.1", 8080, "/v1/apps?page=2", token)
    p2 = doc(b2) if st2 == 200 else None
    if not p1 or p1.get("apps") != seed[:5] or p1.get("next") != "/v1/apps?page=2":
        problems.append("page 1: %s %s" % (st, b1[:200]))
    if not p2 or p2.get("apps") != seed[5:] or p2.get("next") is not None:
        problems.append("page 2: %s %s" % (st2, b2[:200]))
    if [a["name"] for a in seed] != ["catalog", "search", "account", "basket", "help", "returns"]:
        problems.append("the seed register is not the six apps in order")
    st, _, _ = get("127.0.0.1", 8080, "/v1/apps")
    if st != 401:
        problems.append("a read without a token got %s" % st)
    body = {"prefix": "/seed-check/", "origin": {"host": "app-1", "port": 8112}}
    st, _, _ = get("127.0.0.1", 8080, "/v1/apps/seed-check", token, "PUT", body)
    if st != 401:
        problems.append("a write with the read token got %s" % st)


def origin(problems):
    with open("/var/lib/shop-origin/apps.json", encoding="utf-8") as f:
        apps = json.load(f)["apps"]
    if not apps:
        problems.append("no app on this host")
    for name, app in sorted(apps.items()):
        for page, headers in sorted(app["pages"].items()):
            url = "%s%s/seed-check-%s" % (app["prefix"], page, secrets.token_hex(3))
            st, got, body = get("127.0.0.1", app["port"], url)
            d = doc(body) if st == 200 else None
            if not d or d.get("app") != name or d.get("page") != page or d.get("url") != url:
                problems.append("%s %s: %s %s" % (name, page, st, body[:120]))
                continue
            want = {k.lower(): v for k, v in headers}
            have = {k: got[k] for k in CACHING if k in got}
            if have != want:
                problems.append("%s %s: caching headers %s, set %s" % (name, page, have, want))
    st, _, _ = get("127.0.0.1", 9300, "/admin/apps")
    if st != 401:
        problems.append("an admin read without the token got %s" % st)
    st, _, _ = get("127.0.0.1", 8112, "/anything/")
    if st != 404:
        problems.append("a port without an app answered %s" % st)


def edge(problems):
    def twice(path):
        a = get("127.0.0.1", 80, path)
        b = get("127.0.0.1", 80, path)
        return a, b

    tag = secrets.token_hex(3)
    (s1, _, b1), (s2, _, b2) = twice("/catalog/list/seed-%s" % tag)
    d1, d2 = doc(b1), doc(b2)
    if s1 != 200 or not d1 or d1.get("app") != "catalog" or not d2 or d2.get("render") != d1.get("render"):
        problems.append("catalog list: %s %s / %s %s" % (s1, b1[:120], s2, b2[:120]))
    (s1, _, b1), _ = twice("/returns/policy/seed-%s" % tag)
    if s1 != 404:
        problems.append("returns policy answered %s, not the 404 the ticket reports: %s" % (s1, b1[:120]))
    for path in ("/account/profile/seed-%s" % tag, "/search/results/seed-%s" % tag, "/basket/view/seed-%s" % tag):
        (s1, _, b1), (s2, _, b2) = twice(path)
        d1, d2 = doc(b1), doc(b2)
        if s1 != 200 or not d1 or not d2 or d2.get("render") != d1.get("render"):
            problems.append("%s is not kept by the start revision: %s %s / %s %s" % (path, s1, b1[:80], s2, b2[:80]))


problems = []
mode = sys.argv[1] if len(sys.argv) > 1 else ""
if mode == "register":
    register(problems)
elif mode == "origin":
    origin(problems)
elif mode == "edge":
    edge(problems)
else:
    problems.append("usage: seed-check.py register | origin | edge")
print("ok" if not problems else "; ".join(problems))
