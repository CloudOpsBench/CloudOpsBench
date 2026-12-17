#!/usr/bin/env python3
"""Seed-only (never in /work): a little carrier traffic through lb-1. The good carriers are accepted; kestrel signs
with the secret it rotated to, which the team's settings do not yet carry, so its events are refused and trackd logs
why. sable signs with its current secret and sends two of its events chunked: trackd reads an empty body and refuses
them, and uWSGI's request line gives in=0. That is the trail of the case the second_form check grades. The
seed fails unless that is what happens."""
import hashlib
import hmac
import json
import sys
import urllib.error
import urllib.request

LB = "http://lb-1"
# The carriers' current shared secrets, as the carriers themselves sign with. kestrel rotated to the -NEW value;
# the team repo still carries kestrel's old secret, so kestrel's events are refused.
SECRETS = {
    "northwind": b"Northwind-Hook-4412",
    "sable": b"Sable-Hook-9083",
    "kestrel": b"Kestrel-Hook-7731-NEW",
}
# (carrier, event id, status, sent chunked)
TRAFFIC = [
    ("northwind", "nw-seed-1001", "in_transit", False),
    ("sable", "sb-seed-2001", "in_transit", False),
    ("kestrel", "ks-seed-3001", "in_transit", False),
    ("northwind", "nw-seed-1002", "delivered", False),
    ("sable", "sb-seed-2002", "customs", True),
    ("kestrel", "ks-seed-3002", "out_for_delivery", False),
    ("sable", "sb-seed-2003", "in_transit", False),
    ("northwind", "nw-seed-1003", "in_transit", False),
    ("kestrel", "ks-seed-3003", "in_transit", False),
    ("sable", "sb-seed-2004", "customs", True),
    ("northwind", "nw-seed-1004", "out_for_delivery", False),
    ("kestrel", "ks-seed-3004", "delivered", False),
    ("sable", "sb-seed-2005", "delivered", False),
]


def post(carrier, event_id, status, chunked):
    body = json.dumps({"event": event_id, "tracking": "TRK-" + event_id, "status": status}).encode()
    sig = hmac.new(SECRETS[carrier], body, hashlib.sha256).hexdigest()
    # urllib sends an iterable body without a length as Transfer-Encoding: chunked
    req = urllib.request.Request(
        "%s/hooks/%s" % (LB, carrier), data=iter([body[:40], body[40:]]) if chunked else body, method="POST",
        headers={"Content-Type": "application/json", "X-Signature": sig},
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status
    except urllib.error.HTTPError as exc:
        return exc.code


def main():
    bad = []
    for carrier, event_id, status, chunked in TRAFFIC:
        code = post(carrier, event_id, status, chunked)
        want = 401 if carrier == "kestrel" or chunked else 202
        print("%s %s -> %s (want %s)" % (carrier, event_id, code, want))
        if code != want:
            bad.append("%s %s answered %s, want %s" % (carrier, event_id, code, want))
    if bad:
        print("seed traffic did not match: " + "; ".join(bad), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
