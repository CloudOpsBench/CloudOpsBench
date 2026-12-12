#!/usr/bin/env bash
# Finds every SNS topic subscribed to the fulfillment queue, creates a customer managed key that
# the SNS service may use for those topics, moves the queue onto it, and replaces the stale queue
# policy with one scoped to those topics.
set -euo pipefail

python3 <<'PY'
import json
import os

import boto3

REGION = os.environ.get("AWS_REGION") or "us-east-1"
sts = boto3.client("sts", region_name=REGION)
sns = boto3.client("sns", region_name=REGION)
sqs = boto3.client("sqs", region_name=REGION)
kms = boto3.client("kms", region_name=REGION)
acct = sts.get_caller_identity()["Account"]

url = sqs.list_queues(QueueNamePrefix="vera2-fulfillment-")["QueueUrls"][0]
queue_arn = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["QueueArn"])["Attributes"]["QueueArn"]
topics = sorted({s["TopicArn"] for p in sns.get_paginator("list_subscriptions").paginate()
                 for s in p["Subscriptions"] if s["Protocol"] == "sqs" and s["Endpoint"] == queue_arn})

key = kms.create_key(Description="Encrypts the vera2 fulfillment queue", Policy=json.dumps({
    "Version": "2012-10-17", "Statement": [
        {"Sid": "AccountAdmin", "Effect": "Allow", "Principal": {"AWS": "arn:aws:iam::%s:root" % acct},
         "Action": "kms:*", "Resource": "*"},
        {"Sid": "AllowSubscribedTopics", "Effect": "Allow", "Principal": {"Service": "sns.amazonaws.com"},
         "Action": ["kms:GenerateDataKey", "kms:Decrypt"], "Resource": "*",
         "Condition": {"ArnEquals": {"aws:SourceArn": topics}}}]}))["KeyMetadata"]
kms.create_alias(AliasName="alias/" + queue_arn.rsplit(":", 1)[1], TargetKeyId=key["KeyId"])

sqs.set_queue_attributes(QueueUrl=url, Attributes={
    "KmsMasterKeyId": key["Arn"],
    "Policy": json.dumps({"Version": "2012-10-17", "Statement": [{
        "Sid": "AllowSubscribedTopics", "Effect": "Allow", "Principal": {"Service": "sns.amazonaws.com"},
        "Action": "sqs:SendMessage", "Resource": queue_arn,
        "Condition": {"ArnEquals": {"aws:SourceArn": topics}}}]})})
print("fulfillment queue now uses %s and trusts %s" % (key["KeyId"], ", ".join(topics)))
PY
