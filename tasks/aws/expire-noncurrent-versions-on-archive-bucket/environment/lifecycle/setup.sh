#!/usr/bin/env bash
# Seeds a versioned audit exports bucket with three lifecycle rules, multi-version objects under
# several prefixes and a deleted object, and a second team's bucket with its own lifecycle rule.
# Records the state in seed_state.json.
set -euo pipefail
export MSYS_NO_PATHCONV=1

python3 <<'SEEDPY'
"""Seeds the audit exports bucket and a decoy bucket."""
import json
import os
import secrets as pysecrets

import boto3

REGION = os.environ.get("AWS_REGION") or "us-east-1"
sfx = pysecrets.token_hex(4)
s3 = boto3.client("s3", region_name=REGION)

AUDIT = "vera2-audit-exports-%s" % sfx
OTHER = "vera2-analytics-scratch-%s" % sfx

audit_rules = [
    {"ID": "archive-ledger-exports", "Status": "Enabled",
     "Filter": {"And": {"Prefix": "ledger/", "Tags": [{"Key": "retention", "Value": "long"}]}},
     "Transitions": [{"Days": 30, "StorageClass": "STANDARD_IA"}, {"Days": 180, "StorageClass": "GLACIER"}],
     "NoncurrentVersionTransitions": [{"NoncurrentDays": 7, "StorageClass": "GLACIER"}]},
    {"ID": "expire-tmp-exports", "Status": "Enabled", "Filter": {"Prefix": "tmp/"},
     "Expiration": {"Days": 3}},
    {"ID": "abort-incomplete-uploads", "Status": "Enabled", "Filter": {},
     "AbortIncompleteMultipartUpload": {"DaysAfterInitiation": 7}},
]
other_rules = [{"ID": "expire-scratch", "Status": "Enabled", "Filter": {"Prefix": ""},
                "Expiration": {"Days": 14}, "NoncurrentVersionExpiration": {"NoncurrentDays": 1}}]

for name, team in ((AUDIT, "audit"), (OTHER, "analytics")):
    s3.create_bucket(Bucket=name)
    s3.put_bucket_tagging(Bucket=name, Tagging={"TagSet": [{"Key": "team", "Value": team}]})
    s3.put_bucket_versioning(Bucket=name, VersioningConfiguration={"Status": "Enabled"})
s3.put_bucket_lifecycle_configuration(Bucket=AUDIT, LifecycleConfiguration={"Rules": audit_rules})
s3.put_bucket_lifecycle_configuration(Bucket=OTHER, LifecycleConfiguration={"Rules": other_rules})

objects = {"ledger/2026-11.csv": "retention=long", "ledger/2026-12.csv": "retention=long",
           "reports/daily/2026-12-01.json": "", "manifests/2026-12.json": "",
           "exports/customers.parquet": "", "tmp/run-881.json": ""}
for key, tags in objects.items():
    for revision in range(3):
        s3.put_object(Bucket=AUDIT, Key=key, Tagging=tags, Body=("%s revision %d\n" % (key, revision)).encode())
s3.delete_object(Bucket=AUDIT, Key="exports/customers.parquet")
s3.delete_object(Bucket=AUDIT, Key="ledger/2026-11.csv")
s3.put_object(Bucket=OTHER, Key="scratch/query.sql", Body=b"select 1\n")


def lifecycle(bucket):
    return s3.get_bucket_lifecycle_configuration(Bucket=bucket)["Rules"]


state = {
    "region": REGION, "sfx": sfx, "bucket": AUDIT, "other_bucket": OTHER,
    "retained_prefix": "ledger/", "expiring_prefixes": ["exports/", "manifests/", "reports/", "tmp/"],
    "keys": sorted(objects), "rules": lifecycle(AUDIT), "other_rules": lifecycle(OTHER),
}
with open(os.path.join(os.environ.get("TASK_STATE_DIR") or ".", "seed_state.json"), "w") as fh:
    json.dump(state, fh, indent=2, default=str)
print("seeded audit exports bucket %s" % AUDIT)
SEEDPY
