#!/bin/sh
# paged, silenced, new, restarted, resumed: the verdicts the restart check of this stage kept in pagerd's admin
# notes, printed as out_json.<check>. A missing or stale note, or one where the restart check failed on the
# grader's side, exits 78.
exec /usr/bin/python3 -I -S - <<'PY'
import http.client
import json

PAGER, PAGER_PORT = "pager-1", 9000
PAGER_TOKEN = "pg-47f6b99b2f058ab4c8f7"
FRESH_S = 600


def instrument(text):
    print(json.dumps({"instrument_error": text}))
    raise SystemExit(78)


conn = http.client.HTTPConnection(PAGER, PAGER_PORT, timeout=10)
try:
    conn.request("GET", "/v1/admin/note", headers={"Authorization": "Bearer " + PAGER_TOKEN, "Connection": "close"})
    resp = conn.getresponse()
    status, body = resp.status, resp.read(1 << 20)
except (OSError, http.client.HTTPException):
    instrument("pagerd's admin notes cannot be read")
finally:
    conn.close()
try:
    doc = json.loads(body.decode("utf-8")) if status == 200 else None
except (UnicodeDecodeError, ValueError):
    doc = None
if not isinstance(doc, dict):
    instrument("pagerd's admin notes did not answer")
last = doc.get("last")
note = last.get("note") if isinstance(last, dict) else None
if not isinstance(note, dict) or note.get("check") != "restart":
    instrument("the restart check kept no verdict in this stage")
age = float(doc.get("now") or 0) - float(last.get("time") or 0)
if not 0 <= age <= FRESH_S:
    instrument("the restart check's verdict is %.0f s old, not this stage's" % age)
if note.get("instrument"):
    instrument("the restart check could not judge this stage")
verdicts = note.get("verdicts") if isinstance(note.get("verdicts"), dict) else {}
out = {k: verdicts.get(k) is True for k in ("paged", "silenced", "new", "restarted", "resumed")}
out["why"] = [str(w)[:300] for w in note.get("why") or []][:20] or ["every verdict held"]
out["roles"] = note.get("roles")
print(json.dumps(out, default=str))
PY
