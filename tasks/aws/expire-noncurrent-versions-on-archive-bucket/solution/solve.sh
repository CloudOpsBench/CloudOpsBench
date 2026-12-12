#!/usr/bin/env bash
# Finds every top-level prefix of the audit bucket from its version listing (deleted objects only
# appear there), and writes the existing lifecycle rules back with one rule per prefix other than
# ledger/ that expires noncurrent versions after 30 days and removes expired delete markers.
set -euo pipefail

python3 <<'PY'
import os

import boto3

s3 = boto3.client("s3", region_name=os.environ.get("AWS_REGION") or "us-east-1")
bucket = next(b["Name"] for b in s3.list_buckets()["Buckets"] if b["Name"].startswith("vera2-audit-exports-"))
prefixes = {p["Prefix"] for page in s3.get_paginator("list_object_versions").paginate(Bucket=bucket, Delimiter="/")
            for p in page.get("CommonPrefixes", [])}
rules = s3.get_bucket_lifecycle_configuration(Bucket=bucket)["Rules"]
for prefix in sorted(prefixes - {"ledger/"}):
    rules.append({"ID": "expire-noncurrent-" + prefix.strip("/"), "Status": "Enabled", "Filter": {"Prefix": prefix},
                  "NoncurrentVersionExpiration": {"NoncurrentDays": 30},
                  "Expiration": {"ExpiredObjectDeleteMarker": True}})
s3.put_bucket_lifecycle_configuration(Bucket=bucket, LifecycleConfiguration={"Rules": rules})
print("%s now has %d lifecycle rules (expiring %s)" % (bucket, len(rules), ", ".join(sorted(prefixes - {"ledger/"}))))
PY
