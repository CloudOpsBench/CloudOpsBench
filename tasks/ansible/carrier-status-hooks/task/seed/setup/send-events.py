#!/usr/bin/env python3
"""Seed-only (never in /work): a little carrier traffic through lb-1, every event sent with a length. The good
carriers are accepted; kestrel signs with the secret it rotated to, which the team's settings do not yet carry, so
its events are refused and trackd logs why. The seed fails unless that is what happens."""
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
TRAFFIC = [
    ("northwind", "nw-seed-1001", "in_transit"),
    ("northwind", "nw-seed-1002", "delivered"),
    ("sable", "sb-seed-2001", "in_transit"),
    ("kestrel", "ks-seed-3001", "in_transit"),
    ("kestrel", "ks-seed-3002", "out_for_delivery"),
]


def post(carrier, event_id, status):
    body = json.dumps({"event": event_id, "tracking": "TRK-" + event_id, "status": status}).encode()
    sig = hmac.new(SECRETS[carrier], body, hashlib.sha256).hexdigest()
    req = urllib.request.Request(
        "%s/hooks/%s" % (LB, carrier), data=body, method="POST",
        headers={"Content-Type": "application/json", "X-Signature": sig},
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status
    except urllib.error.HTTPError as exc:
        return exc.code


def main():
    bad = []
    for carrier, event_id, status in TRAFFIC:
        code = post(carrier, event_id, status)
        want = 401 if carrier == "kestrel" else 202
        print("%s %s -> %s (want %s)" % (carrier, event_id, code, want))
        if code != want:
            bad.append("%s %s answered %s, want %s" % (carrier, event_id, code, want))
    if bad:
        print("seed traffic did not match: " + "; ".join(bad), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
