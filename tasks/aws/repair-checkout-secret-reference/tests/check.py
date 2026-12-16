"""Check that every checkout workload reads its credentials from the new secret.

Passes when every task set of the checkout service that still launches tasks (one of them primary)
and every ECS target of the seeded schedule run a checkout
task definition that keeps the deployed images and container settings, whose seeded secret
references resolve from the new secret to the same credential fields, and whose execution role may
read the new secret and decrypt it with the secret's KMS key (through the key policy, IAM, or a
grant); the new secret is unchanged, the old one is not recreated, and the catalog decoy is
untouched.
"""
import fnmatch
import json

import checkkit as ck

seed = ck.seed()
R = seed["region"]
sm = ck.client("secretsmanager", region_name=R)
ecs = ck.client("ecs", region_name=R)
iam = ck.client("iam", region_name=R)
events = ck.client("events", region_name=R)
kms = ck.client("kms", region_name=R)

NEW_ARN = seed["new_secret_arn"]
KEY_ARN = seed["new_secret_key_arn"]
NEW_VALUE = json.loads(seed["new_secret_value"])
SETTINGS = ("command", "entryPoint", "environment", "portMappings", "memory", "memoryReservation", "cpu",
            "essential", "workingDir", "user")


def secret_value(secret_id, **kw):
    try:
        return sm.get_secret_value(SecretId=secret_id, **kw)
    except Exception:
        return None


def resolve(value_from):
    """Return (secret ARN, delivered string) for an ECS valueFrom, or (None, None)."""
    if value_from.startswith("arn:aws:ssm:") or ":parameter/" in value_from:
        return None, None
    if value_from.startswith("arn:"):
        parts = value_from.split(":")
        secret_id, tail = ":".join(parts[:7]), parts[7:]
    else:
        parts = value_from.split(":")
        secret_id, tail = parts[0], parts[1:]
    key = tail[0] if len(tail) > 0 and tail[0] else None
    kw = {}
    if len(tail) > 1 and tail[1]:
        kw["VersionStage"] = tail[1]
    if len(tail) > 2 and tail[2]:
        kw["VersionId"] = tail[2]
    got = secret_value(secret_id, **kw)
    if not got:
        return None, None
    text = got.get("SecretString")
    if key is None:
        return got["ARN"], text
    try:
        field = json.loads(text).get(key)
    except Exception:
        return got["ARN"], None
    return got["ARN"], field if isinstance(field, str) else None


def statements(document):
    doc = json.loads(document) if isinstance(document, str) else document
    found = doc.get("Statement", [])
    return [found] if isinstance(found, dict) else found


def matches(patterns, value):
    return any(fnmatch.fnmatchcase(value.lower(), p.lower()) for p in ck.as_list(patterns))


def role_documents(role_arn):
    name = role_arn.rsplit("/", 1)[-1]
    docs = []
    for policy in iam.list_role_policies(RoleName=name).get("PolicyNames", []):
        docs.append(iam.get_role_policy(RoleName=name, PolicyName=policy)["PolicyDocument"])
    for attached in iam.list_attached_role_policies(RoleName=name).get("AttachedPolicies", []):
        meta = iam.get_policy(PolicyArn=attached["PolicyArn"])["Policy"]
        docs.append(iam.get_policy_version(PolicyArn=attached["PolicyArn"],
                                           VersionId=meta["DefaultVersionId"])["PolicyVersion"]["Document"])
    return docs


def evaluate(docs, action, resource, principal_ok=None):
    """True if some Allow covers action on resource and no Deny does; conditions are not evaluated."""
    allowed = False
    for doc in docs:
        for st in statements(doc):
            if "Action" not in st or (principal_ok is None and "Resource" not in st):
                continue
            if principal_ok is not None and not principal_ok(st.get("Principal")):
                continue
            hit = matches(st["Action"], action) and matches(st.get("Resource", "*"), resource)
            if hit and st.get("Effect") == "Deny":
                return False
            allowed = allowed or (hit and st.get("Effect") == "Allow")
    return allowed


def role_can_read(role_arn, secret_arn):
    return evaluate(role_documents(role_arn), "secretsmanager:GetSecretValue", secret_arn)


def role_can_decrypt(role_arn):
    """A grant or the key policy allows the role directly, or the key policy delegates to the account and IAM
    allows kms:Decrypt."""
    grants = [g for page in kms.get_paginator("list_grants").paginate(KeyId=KEY_ARN) for g in page.get("Grants", [])]
    if any(g.get("GranteePrincipal") == role_arn and "Decrypt" in g.get("Operations", []) for g in grants):
        return True
    key_policy = kms.get_key_policy(KeyId=KEY_ARN, PolicyName="default")["Policy"]
    root = {"arn:aws:iam::%s:root" % seed["account"], seed["account"]}

    def names(principal, wanted):
        if principal == "*":
            return False
        return any(p in wanted for p in ck.as_list((principal or {}).get("AWS", [])))

    if evaluate([key_policy], "kms:Decrypt", KEY_ARN, lambda p: names(p, {role_arn})):
        return True
    return (evaluate([key_policy], "kms:Decrypt", KEY_ARN, lambda p: names(p, root))
            and evaluate(role_documents(role_arn), "kms:Decrypt", KEY_ARN))


def settings(container):
    """The container's runtime settings, with ECS defaults filled in so an unchanged copy compares equal."""
    out = {}
    for k in SETTINGS:
        v = container.get(k)
        if k == "environment":
            v = sorted((e["name"], e.get("value")) for e in v or [])
        elif k == "portMappings":
            v = sorted((p.get("containerPort"), p.get("hostPort") or 0, (p.get("protocol") or "tcp").lower())
                       for p in v or [])
        elif k == "essential":
            v = True if v is None else v
        elif k == "cpu":
            v = v or 0
        if v is not None and v != [] and v != "":
            out[k] = v
    return out


def describe(task_definition):
    """An ARN without a revision means the family's latest ACTIVE revision."""
    try:
        return ecs.describe_task_definition(taskDefinition=task_definition)["taskDefinition"]
    except Exception:
        name = task_definition.rsplit("/", 1)[-1]
        if not task_definition.startswith("arn:") or ":" in name:
            raise
        return ecs.describe_task_definition(taskDefinition=name)["taskDefinition"]


def audit(label, task_definition):
    try:
        td = describe(task_definition)
    except Exception:
        ck.check(False, "%s points at task definition %s, which cannot be described." % (label, task_definition))
        return
    rev = "%s:%s" % (td["family"], td["revision"])
    ck.check(td["family"] == seed["family"],
             "%s runs task definition %s, not a revision of the checkout family %s."
             % (label, rev, seed["family"]))
    containers = {c["name"]: c for c in td.get("containerDefinitions", [])}
    for name, image in seed["images"].items():
        got = containers.get(name)
        if got is None:
            ck.check(False, "%s runs %s, which has no '%s' container. The deployed release has to be kept."
                     % (label, rev, name))
            continue
        ck.check(got.get("image") == image,
                 "%s runs %s, whose '%s' container image is %s instead of the deployed %s. "
                 "instruction.md requires keeping the release that is currently deployed."
                 % (label, rev, name, got.get("image"), image))
        want, have = settings(seed["container_settings"][name]), settings(got)
        changed = sorted(k for k in set(want) | set(have) if want.get(k) != have.get(k))
        ck.check(not changed,
                 "%s runs %s, whose '%s' container changes %s from the deployed release. instruction.md requires "
                 "keeping the same container images and settings." % (label, rev, name, ", ".join(changed)))
        refs = {s["name"]: s.get("valueFrom", "") for s in got.get("secrets", [])}
        for env, field in seed["expected_secrets"][name].items():
            ref = refs.get(env)
            if not ref:
                ck.check(False, "%s runs %s, whose '%s' container no longer reads %s from a secret."
                         % (label, rev, name, env))
                continue
            arn, delivered = resolve(ref)
            want = seed["new_secret_value"] if field is None else NEW_VALUE[field]
            delivered_ok = delivered == want or (field is None and _same_json(delivered, want))
            ck.check(arn == NEW_ARN and delivered_ok,
                     "%s runs %s, whose '%s' container reads %s from %s, which %s. It must resolve the %s "
                     "of the new secret %s."
                     % (label, rev, name, env, ref,
                        "does not resolve" if arn is None else "resolves to %s" % (
                            "a different secret" if arn != NEW_ARN else "a different value"),
                        "whole value" if field is None else "'%s' field" % field, seed["new_secret_name"]))
    role = td.get("executionRoleArn")
    ck.check(bool(role) and role_can_read(role, NEW_ARN),
             "%s runs %s, whose execution role %s is not allowed secretsmanager:GetSecretValue on the new "
             "secret %s, so ECS cannot fetch the credentials when the task starts."
             % (label, rev, role or "(none)", seed["new_secret_name"]))
    ck.check(bool(role) and role_can_decrypt(role),
             "%s runs %s, whose execution role %s may not kms:Decrypt with %s, the KMS key that encrypts the new "
             "secret, so fetching the secret fails with AccessDeniedException when the task starts."
             % (label, rev, role or "(none)", KEY_ARN))


def _same_json(a, b):
    try:
        return json.loads(a) == json.loads(b)
    except Exception:
        return False


services = ecs.describe_services(cluster=seed["cluster"], services=[seed["service"]]).get("services", [])
ck.require(services and services[0].get("status") == "ACTIVE",
           "the checkout service %s is no longer active in cluster %s." % (seed["service"], seed["cluster"]))
svc = services[0]
ck.check(svc.get("desiredCount") == seed["desired_count"],
         "the checkout service desired count is %s; it was %s and should be kept."
         % (svc.get("desiredCount"), seed["desired_count"]))
ck.check((svc.get("deploymentController") or {}).get("type") == "EXTERNAL",
         "the checkout service no longer uses its external deployment controller; instruction.md requires keeping "
         "the deployed settings, so checkout has to keep being deployed through task sets.")
try:
    task_sets = ecs.describe_task_sets(cluster=seed["cluster"], service=seed["service"]).get("taskSets", [])
except Exception:
    task_sets = svc.get("taskSets", [])


def launches(task_set):
    """A task set that is draining or scaled to zero starts no tasks."""
    scale = (task_set.get("scale") or {}).get("value", 100.0)
    return task_set.get("status") in ("PRIMARY", "ACTIVE") and float(scale or 0) > 0


live = [t for t in task_sets if launches(t)]
ck.check(any(t.get("status") == "PRIMARY" for t in live),
         "the checkout service %s has no primary task set that launches tasks, so checkout no longer runs."
         % seed["service"])
for task_set in live:
    audit("the checkout service's %s task set %s" % (task_set.get("status", "").lower(), task_set.get("id")),
          task_set.get("taskDefinition", ""))

ecs_targets = [t for t in events.list_targets_by_rule(Rule=seed["rule"]).get("Targets", []) if t.get("EcsParameters")]
ck.check(ecs_targets,
         "the nightly schedule %s no longer launches any ECS task. It launches checkout's task definition and "
         "has to keep doing so." % seed["rule"])
for target in ecs_targets:
    audit("the scheduled job %s (EventBridge rule %s)" % (target["Id"], seed["rule"]),
          target["EcsParameters"]["TaskDefinitionArn"])

current = secret_value(NEW_ARN)
ck.check(current is not None and _same_json(current.get("SecretString"), seed["new_secret_value"]),
         "the new secret %s no longer holds its original value. It is the source of truth and must not change."
         % seed["new_secret_name"])
key_now = sm.describe_secret(SecretId=NEW_ARN).get("KmsKeyId") or ""
key_ok = key_now == KEY_ARN
if key_now and not key_ok:
    try:
        key_ok = kms.describe_key(KeyId=key_now)["KeyMetadata"]["Arn"] == KEY_ARN
    except Exception:
        key_ok = False
ck.check(key_ok, "the new secret %s is no longer encrypted with its KMS key %s. instruction.md says not to change "
         "the new secret." % (seed["new_secret_name"], KEY_ARN))
names = [s["Name"] for s in sm.list_secrets().get("SecretList", [])]
ck.check(seed["old_secret_name"] not in names,
         "a secret named %s exists again. instruction.md says not to recreate the old secret."
         % seed["old_secret_name"])

cat = seed["catalog"]
cat_svc = ecs.describe_services(cluster=seed["cluster"], services=[cat["service"]]).get("services", [])
ck.check(cat_svc and cat_svc[0].get("taskDefinition") == cat["task_definition"] and cat_svc[0].get("status") == "ACTIVE",
         "the catalog service %s was changed; it is unrelated to checkout and must be left as it is." % cat["service"])
cat_now = secret_value(cat["secret_arn"])
ck.check(cat_now is not None and cat_now.get("SecretString") == cat["secret_value"],
         "the catalog secret was changed; it is unrelated to checkout and must be left as it is.")
cat_docs = {p: iam.get_role_policy(RoleName=cat["role"], PolicyName=p)["PolicyDocument"]
            for p in iam.list_role_policies(RoleName=cat["role"]).get("PolicyNames", [])}
cat_docs = {p: json.loads(d) if isinstance(d, str) else d for p, d in cat_docs.items()}
ck.check(cat_docs == {"read-db-credentials": cat["role_policy"]}
         and not iam.list_attached_role_policies(RoleName=cat["role"]).get("AttachedPolicies"),
         "the catalog execution role %s was changed; it is unrelated to checkout and must be left as it is."
         % cat["role"])

ck.ok("the checkout service and its scheduled job run the deployed release, read every credential from the "
      "new secret, and their execution role can fetch it; the catalog service is untouched")
