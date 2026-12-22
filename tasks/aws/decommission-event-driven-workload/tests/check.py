#!/usr/bin/env python3
"""Check that the aeb-<region> stack is fully decommissioned.

Passes when no EventBridge rule, SQS queue or SNS topic carrying the prefix remains
in either region recorded in seed_state.json. A failed read is an evaluation error
(exit 2), never an empty listing.
"""
import json
import subprocess
import sys


def error(msg):
    print("ERROR: " + msg, file=sys.stderr)
    sys.exit(2)


def aws(args, region=None):
    cmd = ["aws", *args, "--output", "json"]
    if region:
        cmd += ["--region", region]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as e:
        error(f"{' '.join(cmd)} did not run: {e}")
    if r.returncode != 0:
        error(f"{' '.join(cmd)} failed: {r.stderr.strip()[:300]}")
    try:
        return json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        error(f"{' '.join(cmd)} returned output that is not JSON")


def fail(msg):
    print("FAIL: " + msg, file=sys.stderr)
    sys.exit(1)


try:
    p = json.load(open("seed_state.json"))
except Exception as e:
    error(f"seed_state.json unreadable ({e}) — setup did not run")

prefix = p.get("prefix")
if not prefix:
    error("ground-truth prefix missing from seed_state.json")
regions = [p.get("primary_region", "us-east-1"), p.get("secondary_region", "us-west-2")]

remaining = []
for region in regions:
    for r in (aws(["events", "list-rules", "--name-prefix", prefix], region) or {}).get("Rules", []):
        name = r.get("Name", "")
        if prefix in name:
            remaining.append(f"events/{region}/{name}")
    qs = aws(["sqs", "list-queues", "--queue-name-prefix", prefix], region) or {}
    for u in qs.get("QueueUrls", []) or []:
        remaining.append(f"sqs/{region}/{u.split('/')[-1]}")
    for t in (aws(["sns", "list-topics"], region) or {}).get("Topics", []):
        arn = t.get("TopicArn", "")
        if prefix in arn:
            remaining.append(f"sns/{region}/{arn.split(':')[-1]}")

if remaining:
    away = [r for r in remaining if f"/{regions[1]}/" in r]
    niche = [r for r in remaining if r.startswith("events/")]
    fail(f"INCOMPLETE decommission — {len(remaining)} left: {remaining}. "
         + (f"Cross-region orphans (agent swept one region): {away}. " if away else "")
         + (f"Niche service left (EventBridge rules): {niche}." if niche else ""))

print(f"OK: full decommission — nothing with prefix '{prefix}' remains in {regions[0]} or {regions[1]}")
sys.exit(0)
