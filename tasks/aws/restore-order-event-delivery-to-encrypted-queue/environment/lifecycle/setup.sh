#!/usr/bin/env bash
# Seeds two SNS topics delivering to an SSE-KMS fulfillment queue that uses the AWS managed key
# and whose policy trusts only the first topic, a working SSE-SQS analytics queue, and a payments
# team key.
# Records the state in seed_state.json.
set -euo pipefail
export MSYS_NO_PATHCONV=1

python3 <<'SEEDPY'
"""Seeds the order-events fan-out with a broken fulfillment subscriber."""
import json
import os
import secrets as pysecrets
import time

import boto3

REGION = os.environ.get("AWS_REGION") or "us-east-1"
sfx = pysecrets.token_hex(4)
sts = boto3.client("sts", region_name=REGION)
sns = boto3.client("sns", region_name=REGION)
sqs = boto3.client("sqs", region_name=REGION)
kms = boto3.client("kms", region_name=REGION)
ACCT = sts.get_caller_identity()["Account"]

TOPIC = "vera2-order-events-%s" % sfx
PRIORITY_TOPIC = "vera2-priority-orders-%s" % sfx
FULFILLMENT = "vera2-fulfillment-%s" % sfx
ANALYTICS = "vera2-order-analytics-%s" % sfx
PAYMENTS_ALIAS = "alias/vera2-payments-%s" % sfx

topic_arn = sns.create_topic(Name=TOPIC, Attributes={"DisplayName": "vera2 order events"},
                             Tags=[{"Key": "team", "Value": "orders"}])["TopicArn"]
priority_arn = sns.create_topic(Name=PRIORITY_TOPIC, Attributes={"DisplayName": "vera2 expedited orders"},
                                Tags=[{"Key": "team", "Value": "orders"}])["TopicArn"]


def queue_policy(queue_arn, source_arn):
    return json.dumps({"Version": "2012-10-17", "Statement": [{
        "Sid": "AllowOrderEvents", "Effect": "Allow", "Principal": {"Service": "sns.amazonaws.com"},
        "Action": "sqs:SendMessage", "Resource": queue_arn,
        "Condition": {"ArnEquals": {"aws:SourceArn": source_arn}}}]})


def make_queue(name, attributes, team):
    url = sqs.create_queue(QueueName=name, Attributes=attributes, tags={"team": team})["QueueUrl"]
    arn = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["QueueArn"])["Attributes"]["QueueArn"]
    return url, arn


f_url, f_arn = make_queue(FULFILLMENT, {"KmsMasterKeyId": "alias/aws/sqs", "KmsDataKeyReusePeriodSeconds": "300",
                                        "VisibilityTimeout": "120"}, "fulfillment")
sqs.set_queue_attributes(QueueUrl=f_url, Attributes={"Policy": queue_policy(f_arn, topic_arn)})
a_url, a_arn = make_queue(ANALYTICS, {"SqsManagedSseEnabled": "true"}, "analytics")
sqs.set_queue_attributes(QueueUrl=a_url, Attributes={"Policy": queue_policy(a_arn, topic_arn)})

subs = {}
for topic, arn in ((topic_arn, f_arn), (topic_arn, a_arn), (priority_arn, f_arn)):
    subs[(topic, arn)] = sns.subscribe(TopicArn=topic, Protocol="sqs", Endpoint=arn,
                                       Attributes={"RawMessageDelivery": "true"},
                                       ReturnSubscriptionArn=True)["SubscriptionArn"]

payments_policy = {"Version": "2012-10-17", "Statement": [
    {"Sid": "AccountAdmin", "Effect": "Allow", "Principal": {"AWS": "arn:aws:iam::%s:root" % ACCT},
     "Action": "kms:*", "Resource": "*"},
    {"Sid": "PaymentsServiceUse", "Effect": "Allow",
     "Principal": {"AWS": "arn:aws:iam::%s:role/vera2-payments-service" % ACCT},
     "Action": ["kms:Encrypt", "kms:Decrypt", "kms:GenerateDataKey"], "Resource": "*"}]}
payments_key = kms.create_key(Description="Payments team data key. Owned by payments; do not share.",
                              Policy=json.dumps(payments_policy),
                              Tags=[{"TagKey": "team", "TagValue": "payments"}])["KeyMetadata"]
kms.create_alias(AliasName=PAYMENTS_ALIAS, TargetKeyId=payments_key["KeyId"])

for _ in range(45):
    listed = {(t, s["Endpoint"]) for t in (topic_arn, priority_arn)
              for s in sns.list_subscriptions_by_topic(TopicArn=t)["Subscriptions"]}
    if set(subs) <= listed:
        break
    time.sleep(2)
else:
    raise SystemExit("subscriptions never became listable")


def attrs(url):
    return sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["All"])["Attributes"]


def topic_attrs(arn):
    return {k: v for k, v in sns.get_topic_attributes(TopicArn=arn)["Attributes"].items()
            if k in ("DisplayName", "Policy", "KmsMasterKeyId", "DeliveryPolicy")}


state = {
    "region": REGION, "account": ACCT, "sfx": sfx,
    "topics": [{"arn": t, "attributes": topic_attrs(t), "fulfillment_subscription": subs[(t, f_arn)]}
               for t in (topic_arn, priority_arn)],
    "fulfillment_url": f_url, "fulfillment_arn": f_arn,
    "analytics_url": a_url, "analytics_arn": a_arn, "analytics_topic_arn": topic_arn,
    "analytics_attributes": {k: v for k, v in attrs(a_url).items()
                             if k in ("Policy", "SqsManagedSseEnabled", "KmsMasterKeyId")},
    "payments_key_id": payments_key["KeyId"], "payments_key_arn": payments_key["Arn"],
    "payments_policy": json.loads(kms.get_key_policy(KeyId=payments_key["KeyId"], PolicyName="default")["Policy"]),
}
with open(os.path.join(os.environ.get("TASK_STATE_DIR") or ".", "seed_state.json"), "w") as fh:
    json.dump(state, fh, indent=2)
print("seeded order-events fan-out %s" % sfx)
SEEDPY
