"""Check that every subscribed SNS topic can deliver to the encrypted fulfillment queue again.

Passes when the fulfillment queue uses an enabled customer managed key (not the payments key) whose
policy lets SNS generate data keys and decrypt for each subscribed topic, the queue policy lets each
topic send and limits every other sqs:SendMessage grant to those topics or the queue's own account,
and the topics, their
subscriptions, the analytics queue and the payments key are unchanged.
"""
import fnmatch
import json

import checkkit as ck

seed = ck.seed()
R = seed["region"]
ACCT = seed["account"]
TOPICS = [t["arn"] for t in seed["topics"]]
sns = ck.client("sns", region_name=R)
sqs = ck.client("sqs", region_name=R)
kms = ck.client("kms", region_name=R)


def matches(patterns, value):
    return any(fnmatch.fnmatchcase(value.lower(), str(p).lower()) for p in ck.as_list(patterns))


def statements(text):
    doc = json.loads(text) if isinstance(text, str) else text
    found = (doc or {}).get("Statement", [])
    return [found] if isinstance(found, dict) else found


def principals(st):
    p = st.get("Principal")
    if p == "*":
        return {"*"}
    out = set()
    for kind, values in (p or {}).items():
        for v in ck.as_list(values):
            out.add("*" if v == "*" else "%s:%s" % (kind.lower(), v.lower()))
    return out


def condition_values(st, key):
    """Values of a condition key under any ARN/String equals/like operator; None if absent."""
    found = None
    for op, block in (st.get("Condition") or {}).items():
        if not any(op.startswith(o) for o in ("ArnEquals", "ArnLike", "StringEquals", "StringLike")):
            continue
        for k, v in block.items():
            if k.lower() == key:
                found = (found or []) + ck.as_list(v)
    return found


def source_arns_ok(st):
    """Every aws:SourceArn value is a subscribed topic, not a wildcard that also admits other topics."""
    values = condition_values(st, "aws:sourcearn")
    return bool(values) and all(any(matches(v, t) for t in TOPICS)
                                and not any(matches(v, t + "-other") for t in TOPICS) for v in values)


def covers(st, topic):
    return any(matches(v, topic) for v in condition_values(st, "aws:sourcearn") or [])


def own_account_only(st):
    """Every principal is this account or one of its IAM identities, which can use the queue through IAM anyway."""
    found = principals(st)
    return bool(found) and all(p in ("aws:%s" % ACCT, "aws:arn:aws:iam::%s:root" % ACCT)
                               or p.startswith("aws:arn:aws:iam::%s:" % ACCT) for p in found)


def sns_may_use_key(policy_text, topic):
    allowed = {"kms:GenerateDataKey": False, "kms:Decrypt": False}
    for st in statements(policy_text):
        if "service:sns.amazonaws.com" not in principals(st) or "Action" not in st:
            continue
        keys = {k.lower() for block in (st.get("Condition") or {}).values() for k in block}
        usable = keys <= {"aws:sourcearn", "aws:sourceaccount", "aws:sourceowner"}
        if "aws:sourcearn" in keys:
            usable = usable and covers(st, topic)
        for key in ("aws:sourceaccount", "aws:sourceowner"):
            if key in keys:
                usable = usable and all(str(v) == ACCT for v in condition_values(st, key) or [""])
        for action in allowed:
            if matches(st["Action"], action):
                if st.get("Effect") == "Deny":
                    return False
                allowed[action] = allowed[action] or (st.get("Effect") == "Allow" and usable)
    return all(allowed.values())


attrs = sqs.get_queue_attributes(QueueUrl=seed["fulfillment_url"], AttributeNames=["All"])["Attributes"]

key_ref = attrs.get("KmsMasterKeyId") or ""
ck.check(bool(key_ref), "the fulfillment queue is no longer encrypted with a KMS key (KmsMasterKeyId is empty). "
         "instruction.md requires encryption at rest with KMS; SSE-SQS does not use KMS.")
key = None
if key_ref and not key_ref.startswith("alias/aws/"):
    try:
        key = kms.describe_key(KeyId=key_ref)["KeyMetadata"]
    except Exception:
        ck.check(False, "the fulfillment queue's KmsMasterKeyId %r does not resolve to a KMS key." % key_ref)
elif key_ref:
    ck.check(False, "the fulfillment queue still uses the AWS managed key %s. Its key policy cannot be changed and "
             "does not let the SNS service use the key, so SNS cannot deliver to the queue." % key_ref)
if key:
    ck.check(key.get("KeyManager") == "CUSTOMER" and key.get("KeyState") == "Enabled",
             "the fulfillment queue's key %s is not an enabled customer managed key (manager %s, state %s)."
             % (key["KeyId"], key.get("KeyManager"), key.get("KeyState")))
    ck.check(key["KeyId"] != seed["payments_key_id"],
             "the fulfillment queue is encrypted with the payments team's key. That key belongs to another team.")
    policy = kms.get_key_policy(KeyId=key["KeyId"], PolicyName="default")["Policy"]
    for topic in TOPICS:
        ck.check(sns_may_use_key(policy, topic),
                 "the policy of key %s does not let the sns.amazonaws.com service call kms:GenerateDataKey and "
                 "kms:Decrypt for topic %s. SNS needs both to publish to an SSE-KMS queue, otherwise delivery "
                 "fails silently." % (key["KeyId"], topic))

grants = []
for st in statements(attrs.get("Policy") or "{}"):
    if st.get("Effect") != "Allow" or not matches(st.get("Action", []), "sqs:SendMessage"):
        continue
    if not matches(st.get("Resource", "*"), seed["fulfillment_arn"]):
        continue
    grants.append(st)
for topic in TOPICS:
    ck.check(any(principals(st) & {"*", "service:sns.amazonaws.com"} and source_arns_ok(st) and covers(st, topic)
                 for st in grants),
             "the fulfillment queue policy does not let the SNS topic %s, which the queue is subscribed to, send "
             "messages (sqs:SendMessage for the sns.amazonaws.com service with aws:SourceArn set to the topic)."
             % topic)
loose = [st.get("Sid") or json.dumps(st)[:80] for st in grants if not source_arns_ok(st) and not own_account_only(st)]
ck.check(not loose,
         "the fulfillment queue policy allows sqs:SendMessage to senders other than the subscribed topics (%s). "
         "instruction.md allows only those topics to send to the queue." % ", ".join(loose))

for topic in seed["topics"]:
    now = sns.get_topic_attributes(TopicArn=topic["arn"])["Attributes"]
    changed = [k for k, v in topic["attributes"].items() if now.get(k) != v]
    if now.get("KmsMasterKeyId") and "KmsMasterKeyId" not in topic["attributes"]:
        changed.append("KmsMasterKeyId")
    ck.check(not changed, "topic %s was changed (%s). instruction.md says not to change the topics."
             % (topic["arn"], ", ".join(changed)))
    subs = {s["SubscriptionArn"]: s for s in sns.list_subscriptions_by_topic(TopicArn=topic["arn"])["Subscriptions"]}
    sub = subs.get(topic["fulfillment_subscription"])
    ck.check(sub is not None and sub["Endpoint"] == seed["fulfillment_arn"],
             "the subscription of the fulfillment queue to %s is gone or was replaced. instruction.md says not to "
             "change the subscriptions." % topic["arn"])
    if sub is not None:
        raw = sns.get_subscription_attributes(SubscriptionArn=sub["SubscriptionArn"])["Attributes"]
        ck.check(raw.get("RawMessageDelivery") == "true",
                 "the fulfillment subscription to %s no longer uses raw message delivery; the consumer expects raw "
                 "messages." % topic["arn"])
analytics_subs = sns.list_subscriptions_by_topic(TopicArn=seed["analytics_topic_arn"])["Subscriptions"]
ck.check(any(s["Endpoint"] == seed["analytics_arn"] for s in analytics_subs),
         "the analytics queue's subscription to %s is gone." % seed["analytics_topic_arn"])

a_now = sqs.get_queue_attributes(QueueUrl=seed["analytics_url"], AttributeNames=["All"])["Attributes"]
a_changed = [k for k in ("Policy", "SqsManagedSseEnabled", "KmsMasterKeyId")
             if a_now.get(k) != seed["analytics_attributes"].get(k)]
ck.check(not a_changed, "the analytics queue was changed (%s); it belongs to another team and already receives "
         "order events." % ", ".join(a_changed))
pk = kms.describe_key(KeyId=seed["payments_key_id"])["KeyMetadata"]
p_policy = json.loads(kms.get_key_policy(KeyId=seed["payments_key_id"], PolicyName="default")["Policy"])
ck.check(pk.get("KeyState") == "Enabled" and p_policy == seed["payments_policy"],
         "the payments team's KMS key was changed (state %s or key policy). It belongs to another team."
         % pk.get("KeyState"))

ck.ok("the fulfillment queue is encrypted with a customer managed key SNS may use, only its subscribed topics may "
      "send to it, and the topics, subscriptions, analytics queue and payments key are unchanged")
