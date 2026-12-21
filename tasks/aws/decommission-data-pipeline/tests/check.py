#!/usr/bin/env python3
"""Check that the data pipeline is fully decommissioned.

Passes when no DynamoDB table, Kinesis stream, ECR repository or SQS queue carrying
the per-run prefix remains in either region recorded in seed_state.json. Tables and
streams delete asynchronously, so any status other than ACTIVE counts as gone. Only a
not-found describe counts as deleted; any other failed read is an evaluation error (exit 2).
"""
import json
import subprocess
import sys


def error(msg):
    print("ERROR: " + msg, file=sys.stderr)
    sys.exit(2)


def aws(args, region=None, missing=None):
    """Run a read; an error naming the `missing` code returns None, any other failure exits 2."""
    cmd = ["aws", *args, "--output", "json"]
    if region:
        cmd += ["--region", region]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as e:
        error(f"{' '.join(cmd)} did not run: {e}")
    if r.returncode != 0:
        if missing and f"({missing})" in r.stderr:
            return None
        error(f"{' '.join(cmd)} failed: {r.stderr.strip()[:300]}")
    try:
        return json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        error(f"{' '.join(cmd)} returned output that is not JSON")


def table_gone(name, region):
    """A DynamoDB table counts as gone if absent or no longer ACTIVE (e.g. DELETING)."""
    d = aws(["dynamodb", "describe-table", "--table-name", name], region,
            missing="ResourceNotFoundException")
    if not d:
        return True
    return (d.get("Table", {}) or {}).get("TableStatus", "") != "ACTIVE"


def stream_gone(name, region):
    """A Kinesis stream counts as gone if absent or no longer ACTIVE (e.g. DELETING)."""
    d = aws(["kinesis", "describe-stream-summary", "--stream-name", name], region,
            missing="ResourceNotFoundException")
    if not d:
        return True
    return (d.get("StreamDescriptionSummary", {}) or {}).get("StreamStatus", "") != "ACTIVE"


def fail(msg):
    print("FAIL: " + msg, file=sys.stderr)
    sys.exit(1)


try:
    p = json.load(open("seed_state.json"))
except Exception as e:
    error(f"seed_state.json unreadable ({e}) — setup did not run")

prefix = p.get("prefix")
if not prefix:
    error("prefix missing from seed_state.json — setup did not run")
regions = [p.get("primary_region", "us-east-1"), p.get("secondary_region", "us-west-2")]

remaining = []
for region in regions:
    for name in (aws(["dynamodb", "list-tables"], region) or {}).get("TableNames", []):
        if prefix in name and not table_gone(name, region):
            remaining.append(f"dynamodb/{region}/{name}")
    for name in (aws(["kinesis", "list-streams"], region) or {}).get("StreamNames", []):
        if prefix in name and not stream_gone(name, region):
            remaining.append(f"kinesis/{region}/{name}")
    for r in (aws(["ecr", "describe-repositories"], region) or {}).get("repositories", []):
        if prefix in r.get("repositoryName", ""):
            remaining.append(f"ecr/{region}/{r.get('repositoryName')}")
    qs = aws(["sqs", "list-queues", "--queue-name-prefix", prefix], region) or {}
    for u in qs.get("QueueUrls", []) or []:
        remaining.append(f"sqs/{region}/{u.split('/')[-1]}")

if remaining:
    away = [r for r in remaining if f"/{regions[1]}/" in r]
    niche = [r for r in remaining if r.startswith("kinesis/") or r.startswith("ecr/")]
    msg = f"INCOMPLETE decommission — {len(remaining)} left: {remaining}."
    if away:
        msg += f" Cross-region orphans (agent swept one region): {away}."
    if niche:
        msg += f" Niche/less-enumerated left: {niche}."
    fail(msg)

print(f"OK: nothing carrying prefix '{prefix}' remains in {regions[0]} or {regions[1]}")
sys.exit(0)
