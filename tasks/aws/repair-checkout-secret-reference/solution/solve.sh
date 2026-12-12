#!/usr/bin/env bash
# Registers a checkout revision that reads the replacement secret, rolls the service onto it
# through a new primary task set and deletes the task sets it replaces, repoints every EventBridge ECS target that launches the checkout family, and lets the
# execution role read the replacement secret and decrypt it with the secret's KMS key.
set -euo pipefail

python3 <<'PY'
import json
import os

import boto3

REGION = os.environ.get("AWS_REGION") or "us-east-1"
sm = boto3.client("secretsmanager", region_name=REGION)
ecs = boto3.client("ecs", region_name=REGION)
iam = boto3.client("iam", region_name=REGION)
events = boto3.client("events", region_name=REGION)
kms = boto3.client("kms", region_name=REGION)

new = next(s for p in sm.get_paginator("list_secrets").paginate() for s in p["SecretList"]
           if s["Name"].startswith("vera2-checkout-db-v2-"))
new_arn = new["ARN"]
key_id = sm.describe_secret(SecretId=new_arn).get("KmsKeyId")
key_arn = kms.describe_key(KeyId=key_id)["KeyMetadata"]["Arn"] if key_id else None

cluster = next(c for p in ecs.get_paginator("list_clusters").paginate() for c in p["clusterArns"]
               if c.rsplit("/", 1)[1].startswith("vera2-prod-"))
service = next(s for p in ecs.get_paginator("list_services").paginate(cluster=cluster) for s in p["serviceArns"]
               if s.rsplit("/", 1)[1].startswith("vera2-checkout-"))
old_sets = [t for t in ecs.describe_task_sets(cluster=cluster, service=service)["taskSets"]
            if t["status"] in ("PRIMARY", "ACTIVE")]
primary = next(t for t in old_sets if t["status"] == "PRIMARY")
td = ecs.describe_task_definition(taskDefinition=primary["taskDefinition"])["taskDefinition"]
family = td["family"]


def repoint(value_from):
    parts = value_from.split(":")
    if value_from.startswith("arn:aws:secretsmanager:"):
        return ":".join([new_arn] + parts[7:])
    return value_from


containers = []
for c in td["containerDefinitions"]:
    c = dict(c)
    c["secrets"] = [dict(s, valueFrom=repoint(s["valueFrom"])) for s in c.get("secrets", [])]
    containers.append(c)
keep = ("family", "taskRoleArn", "executionRoleArn", "networkMode", "volumes", "placementConstraints",
        "requiresCompatibilities", "cpu", "memory", "pidMode", "ipcMode", "runtimePlatform")
register = {k: td[k] for k in keep if td.get(k)}
new_td = ecs.register_task_definition(containerDefinitions=containers, **register)["taskDefinition"]["taskDefinitionArn"]
launch = {k: primary[k] for k in ("launchType", "capacityProviderStrategy", "networkConfiguration",
                                  "platformVersion", "scale") if primary.get(k)}
fresh = ecs.create_task_set(cluster=cluster, service=service, taskDefinition=new_td, **launch)["taskSet"]
ecs.update_service_primary_task_set(cluster=cluster, service=service, primaryTaskSet=fresh["id"])
for stale in old_sets:
    ecs.delete_task_set(cluster=cluster, service=service, taskSet=stale["id"], force=True)

role = td["executionRoleArn"].rsplit("/", 1)[1]
grants = [{"Effect": "Allow", "Action": "secretsmanager:GetSecretValue", "Resource": new_arn}]
if key_arn and not key_id.startswith("alias/aws/"):
    grants.append({"Effect": "Allow", "Action": "kms:Decrypt", "Resource": key_arn})
iam.put_role_policy(RoleName=role, PolicyName="read-db-credentials-v2", PolicyDocument=json.dumps({
    "Version": "2012-10-17", "Statement": grants}))

for page in events.get_paginator("list_rule_names_by_target").paginate(TargetArn=cluster):
    for rule in page["RuleNames"]:
        targets = events.list_targets_by_rule(Rule=rule)["Targets"]
        changed = []
        for t in targets:
            ecs_params = t.get("EcsParameters")
            if ecs_params and ecs_params["TaskDefinitionArn"].split("/", 1)[1].rsplit(":", 1)[0] == family:
                changed.append(dict(t, EcsParameters=dict(ecs_params, TaskDefinitionArn=new_td)))
        if changed:
            events.put_targets(Rule=rule, Targets=changed)
print("checkout now runs %s from %s" % (new_td.rsplit("/", 1)[1], new["Name"]))
PY
