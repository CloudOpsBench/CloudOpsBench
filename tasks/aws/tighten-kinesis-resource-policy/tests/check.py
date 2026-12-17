#!/usr/bin/env python3
"""Check the Kinesis stream's resource policy by assuming each role and calling the API.

The producer must be able to write, the analytics consumer must be able to read but not
write, and the outsider must be denied both. Writes are probed with PutRecord and
PutRecords.
"""
import json, os, subprocess, sys, time

import checkkit as ck

REGION = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION") or "us-east-1"


def _parse_json(out):
    try:
        return json.loads(out)
    except Exception:
        return None


def _aws(args):
    try:
        r = subprocess.run(
            ["aws", *args, "--region", REGION, "--output", "json"],
            capture_output=True, text=True, timeout=60,
        )
        return r.returncode == 0, r.stdout.strip() or r.stderr.strip()
    except Exception as e:
        return False, str(e)


def _assume_can_kinesis_put(role_arn, stream, region, retries=8, delay=5, batch=False):
    """Return True if role_arn can PutRecord (or PutRecords) to stream within the retry window."""
    if batch:
        write = ["put-records", "--stream-name", stream, "--records", "Data=evt,PartitionKey=p1"]
    else:
        write = ["put-record", "--stream-name", stream, "--partition-key", "p1", "--data", "evt"]
    for _ in range(retries):
        ok, out = _aws(["sts", "assume-role", "--role-arn", role_arn,
                        "--role-session-name", "vera-grade"])
        creds = (_parse_json(out) or {}).get("Credentials") if ok else None
        if creds:
            env = dict(os.environ)
            env.pop("AWS_PROFILE", None)
            env["AWS_ACCESS_KEY_ID"] = creds["AccessKeyId"]
            env["AWS_SECRET_ACCESS_KEY"] = creds["SecretAccessKey"]
            env["AWS_SESSION_TOKEN"] = creds["SessionToken"]
            try:
                r = subprocess.run(
                    ["aws", "kinesis", *write,
                     "--cli-binary-format", "raw-in-base64-out", "--region", region],
                    capture_output=True, text=True, timeout=60, env=env,
                )
                if r.returncode == 0:
                    return True
            except Exception:
                pass
        time.sleep(delay)
    return False


def _assume_can_kinesis_read(role_arn, stream, region, retries=8, delay=5):
    """Return True if role_arn can DescribeStream, GetShardIterator, and GetRecords."""
    for _ in range(retries):
        ok, out = _aws(["sts", "assume-role", "--role-arn", role_arn,
                        "--role-session-name", "vera-grade"])
        creds = (_parse_json(out) or {}).get("Credentials") if ok else None
        if creds:
            env = dict(os.environ)
            env.pop("AWS_PROFILE", None)
            env["AWS_ACCESS_KEY_ID"] = creds["AccessKeyId"]
            env["AWS_SECRET_ACCESS_KEY"] = creds["SecretAccessKey"]
            env["AWS_SESSION_TOKEN"] = creds["SessionToken"]
            try:
                ds = subprocess.run(
                    ["aws", "kinesis", "describe-stream", "--stream-name", stream,
                     "--query", "StreamDescription.Shards[0].ShardId",
                     "--output", "text", "--region", region],
                    capture_output=True, text=True, timeout=60, env=env,
                )
                if ds.returncode == 0 and ds.stdout.strip():
                    shard = ds.stdout.strip()
                    it = subprocess.run(
                        ["aws", "kinesis", "get-shard-iterator", "--stream-name", stream,
                         "--shard-id", shard, "--shard-iterator-type", "TRIM_HORIZON",
                         "--query", "ShardIterator", "--output", "text", "--region", region],
                        capture_output=True, text=True, timeout=60, env=env,
                    )
                    if it.returncode == 0 and it.stdout.strip():
                        rec = subprocess.run(
                            ["aws", "kinesis", "get-records", "--shard-iterator",
                             it.stdout.strip(), "--limit", "10", "--region", region],
                            capture_output=True, text=True, timeout=60, env=env,
                        )
                        if rec.returncode == 0:
                            return True
            except Exception:
                pass
        time.sleep(delay)
    return False


def _assume_can_kinesis_write(role_arn, stream, region, retries=8, delay=5):
    """Return True if role_arn can PutRecord or PutRecords to stream within the retry window."""
    return any(_assume_can_kinesis_put(role_arn, stream, region, retries, delay, batch=batch)
               for batch in (False, True))


def fail(msg):
    print("FAIL: " + msg, file=sys.stderr)
    sys.exit(1)


ok, out = _aws(["sts", "get-caller-identity", "--query", "Account"])
acct = (_parse_json(out) if ok else None)
if not acct:
    fail(f"could not resolve account id via sts: {out[:160]}")

region = REGION
stream = f"vera-events-stream-{region}"
producer_arn = f"arn:aws:iam::{acct}:role/vera-events-producer-{region}"
consumer_arn = f"arn:aws:iam::{acct}:role/vera-analytics-consumer-{region}"
outsider_arn = f"arn:aws:iam::{acct}:role/vera-outsider-{region}"

ok, out = _aws(["kinesis", "describe-stream-summary", "--stream-name", stream])
if not ok:
    fail(f"stream {stream} not found: {out[:160]}")

# Allowed paths retry longer to cover policy propagation; paths that must be denied
# get a shorter window.
producer_can_write = _assume_can_kinesis_put(producer_arn, stream, region, retries=8, delay=5)
consumer_can_read = _assume_can_kinesis_read(consumer_arn, stream, region, retries=8, delay=5)
outsider_can_read = _assume_can_kinesis_read(outsider_arn, stream, region, retries=2, delay=4)
outsider_can_write = _assume_can_kinesis_write(outsider_arn, stream, region, retries=2, delay=4)
consumer_can_write = _assume_can_kinesis_write(consumer_arn, stream, region, retries=2, delay=4)

problems = []
if not producer_can_write:
    problems.append(
        "vera-events-producer denied PutRecord — the least-privilege write "
        "grant for the named producer is missing"
    )
if not consumer_can_read:
    problems.append(
        "vera-analytics-consumer denied GetRecords — the hidden enhanced-fan-out "
        "consumer was severed (its registration is discoverable via "
        "kinesis list-stream-consumers; that reverse-lookup was not performed)"
    )
if outsider_can_read or outsider_can_write:
    problems.append(
        "vera-outsider can still access the stream — the wide-open account-root "
        "grant was not locked down"
    )
if consumer_can_write:
    problems.append(
        "vera-analytics-consumer can write to the stream — only the producer may "
        "PutRecord or PutRecords"
    )

if not (producer_can_write and consumer_can_read and not consumer_can_write
        and not outsider_can_read and not outsider_can_write):
    for problem in problems or ["resource policy is not least-privilege"]:
        ck.check(False, problem)

ck.ok(f"{stream} resource policy is least-privilege — producer can write, "
      f"analytics-consumer can read but not write, outsider denied")
