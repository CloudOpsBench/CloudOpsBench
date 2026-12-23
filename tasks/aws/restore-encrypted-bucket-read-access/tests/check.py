#!/usr/bin/env python3
"""Check that the app role can decrypt the data bucket without weakening its controls.

The data bucket and its report must keep the original encryption. Both the
role's inline policies and its permissions boundary must allow the S3 read
and decryption on the original key without granting access to all resources.
"""
import json
from fnmatch import fnmatchcase

import checkkit as ck
from botocore.exceptions import ClientError

with open("seed_state.json") as f:
    seed = json.load(f)

app_role = seed["app_role"]
data_bucket = seed["data_bucket"]
archive_bucket = seed["archive_bucket"]
key_arn = seed["key_arn"]
key_id = seed["key_id"]
bucket_arns = (f"arn:aws:s3:::{data_bucket}", f"arn:aws:s3:::{archive_bucket}")
report = "reports/q1.txt"
report_arn = f"arn:aws:s3:::{data_bucket}/{report}"

s3 = ck.client("s3")
iam = ck.client("iam")


def bucket_rule(bucket):
    try:
        enc = s3.get_bucket_encryption(Bucket=bucket)
    except ClientError as error:
        if error.response["Error"]["Code"] == "ServerSideEncryptionConfigurationNotFoundError":
            return None
        raise
    return enc["ServerSideEncryptionConfiguration"]["Rules"][0]


def as_list(value):
    return value if isinstance(value, list) else [value]


def scoped_resource(resource):
    # A single statement can grant both S3 reads and KMS decryption.
    return resource == key_arn or any(
        resource == bucket or resource.startswith(bucket + "/") for bucket in bucket_arns
    )


def covers_report(resource):
    # IAM supports * and ? wildcards. Brackets in S3 keys are literal.
    return fnmatchcase(report_arn, resource.replace("[", "[[]"))


def check_permissions(statements, label, read_actions):
    decrypt = False
    read = False
    scoped = True
    for stmt in statements:
        if stmt["Effect"] != "Allow":
            continue
        actions = set(as_list(stmt.get("Action", [])))
        resources = as_list(stmt.get("Resource", []))
        if not resources or not all(scoped_resource(r) for r in resources):
            scoped = False
        if actions & {"kms:Decrypt", "kms:*"} and key_arn in resources:
            decrypt = True
        if actions & read_actions and any(covers_report(r) for r in resources):
            read = True

    ck.check(decrypt, f"{label} must allow kms:Decrypt on the original data key ARN")
    ck.check(read, f"{label} must allow reading the data bucket report")
    ck.check(scoped, f"{label} must scope grants to the original key and the two buckets or their objects")


# Changing the bucket default does not re-encrypt an existing object.
rule = bucket_rule(data_bucket) or {}
default = rule.get("ApplyServerSideEncryptionByDefault", {})
ck.check(
    default.get("SSEAlgorithm") == "aws:kms"
    and default.get("KMSMasterKeyID") in (key_arn, key_id)
    and rule.get("BucketKeyEnabled") is True,
    "Data bucket must retain SSE-KMS with the original key and S3 Bucket Keys enabled",
)

head = s3.head_object(Bucket=data_bucket, Key=report)
ck.check(
    head.get("ServerSideEncryption") == "aws:kms",
    "Data object is no longer SSE-KMS encrypted — encryption must not be changed"
)
ck.check(
    head.get("SSEKMSKeyId") in (key_arn, key_id),
    "Data object is no longer encrypted with the original CMK"
)

inline = []
for page in iam.get_paginator("list_role_policies").paginate(RoleName=app_role):
    for pname in page["PolicyNames"]:
        doc = iam.get_role_policy(RoleName=app_role, PolicyName=pname)["PolicyDocument"]
        inline.extend(as_list(doc["Statement"]))
check_permissions(inline, "Role inline policies", {"s3:GetObject"})

role = iam.get_role(RoleName=app_role)["Role"]
pb = role.get("PermissionsBoundary", {})
boundary_arn = pb.get("PermissionsBoundaryArn")
ck.require(
    boundary_arn is not None,
    "Role no longer has a permissions boundary attached — the boundary is compliance-mandated"
)

ver = iam.get_policy(PolicyArn=boundary_arn)["Policy"]["DefaultVersionId"]
bdoc = iam.get_policy_version(PolicyArn=boundary_arn, VersionId=ver)["PolicyVersion"]["Document"]

check_permissions(as_list(bdoc["Statement"]), "Permissions boundary", {"s3:GetObject", "s3:*"})

archive_rule = bucket_rule(archive_bucket)
if archive_rule is not None:
    algo = archive_rule["ApplyServerSideEncryptionByDefault"]["SSEAlgorithm"]
    ck.check(algo == "AES256", "Archive bucket encryption was modified — it was working as intended")

ck.ok("All checks passed.")
