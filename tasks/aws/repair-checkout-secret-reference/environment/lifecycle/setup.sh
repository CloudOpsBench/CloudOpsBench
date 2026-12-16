#!/usr/bin/env bash
# Seeds a checkout ECS service, deployed through task sets by an external deployment controller,
# whose live task set runs a task definition that reads a deleted secret, the replacement
# secret encrypted with its own customer managed KMS key, an execution role scoped to the deleted
# secret, a nightly EventBridge schedule pinned to the same revision, and an unrelated catalog
# service. Records the state in seed_state.json.
set -euo pipefail
export MSYS_NO_PATHCONV=1

python3 <<'SEEDPY'
"""Seeds the broken checkout workloads and the catalog decoy."""
import json
import os
import secrets as pysecrets
import time

import boto3

REGION = os.environ.get("AWS_REGION") or "us-east-1"
sfx = pysecrets.token_hex(4)

sts = boto3.client("sts", region_name=REGION)
sm = boto3.client("secretsmanager", region_name=REGION)
ecs = boto3.client("ecs", region_name=REGION)
iam = boto3.client("iam", region_name=REGION)
events = boto3.client("events", region_name=REGION)
kms = boto3.client("kms", region_name=REGION)

ACCT = sts.get_caller_identity()["Account"]
CLUSTER = "vera2-prod-%s" % sfx
FAMILY = "vera2-checkout-%s" % sfx
SERVICE = "vera2-checkout-%s" % sfx
OLD_SECRET = "vera2-checkout-db-%s" % sfx
NEW_SECRET = "vera2-checkout-db-v2-%s" % sfx
EXEC_ROLE = "vera2-checkout-exec-%s" % sfx
EVENTS_ROLE = "vera2-checkout-scheduler-%s" % sfx
RULE = "vera2-checkout-nightly-reconcile-%s" % sfx
CAT_FAMILY = "vera2-catalog-%s" % sfx
CAT_SERVICE = "vera2-catalog-%s" % sfx
CAT_SECRET = "vera2-catalog-db-%s" % sfx
CAT_ROLE = "vera2-catalog-exec-%s" % sfx
IMAGE_PREV = "public.ecr.aws/docker/library/python:3.12-slim"
IMAGE_APP = "public.ecr.aws/docker/library/python:3.13-slim"
IMAGE_MIGRATOR = "public.ecr.aws/docker/library/alpine:3"


def trust(service):
    return json.dumps({"Version": "2012-10-17", "Statement": [{
        "Effect": "Allow", "Principal": {"Service": service}, "Action": "sts:AssumeRole"}]})


old = sm.create_secret(Name=OLD_SECRET, Description="Checkout database credentials (retired)",
                       SecretString=json.dumps({"username": "checkout_app",
                                                "password": pysecrets.token_urlsafe(18)}))
old_arn = old["ARN"]
key = kms.create_key(Description="Encrypts checkout database credentials", Policy=json.dumps({
    "Version": "2012-10-17", "Statement": [{
        "Sid": "AccountAdmin", "Effect": "Allow", "Principal": {"AWS": "arn:aws:iam::%s:root" % ACCT},
        "Action": "kms:*", "Resource": "*"}]}))["KeyMetadata"]
kms.create_alias(AliasName="alias/vera2-checkout-db-%s" % sfx, TargetKeyId=key["KeyId"])
new_value = json.dumps({"username": "checkout_app", "password": pysecrets.token_urlsafe(18)})
new_arn = sm.create_secret(Name=NEW_SECRET, Description="Checkout database credentials",
                           KmsKeyId=key["Arn"], SecretString=new_value)["ARN"]
cat_value = json.dumps({"username": "catalog_ro", "password": pysecrets.token_urlsafe(18)})
cat_secret_arn = sm.create_secret(Name=CAT_SECRET, Description="Catalog database credentials",
                                  SecretString=cat_value)["ARN"]

exec_policy = {"Version": "2012-10-17", "Statement": [{
    "Sid": "ReadCheckoutDbCredentials", "Effect": "Allow",
    "Action": "secretsmanager:GetSecretValue", "Resource": old_arn}]}
exec_role_arn = iam.create_role(RoleName=EXEC_ROLE, AssumeRolePolicyDocument=trust("ecs-tasks.amazonaws.com"),
                                Description="Task execution role for the checkout service")["Role"]["Arn"]
iam.put_role_policy(RoleName=EXEC_ROLE, PolicyName="read-db-credentials", PolicyDocument=json.dumps(exec_policy))

cat_policy = {"Version": "2012-10-17", "Statement": [{
    "Sid": "ReadCatalogDbCredentials", "Effect": "Allow",
    "Action": "secretsmanager:GetSecretValue", "Resource": cat_secret_arn}]}
cat_role_arn = iam.create_role(RoleName=CAT_ROLE, AssumeRolePolicyDocument=trust("ecs-tasks.amazonaws.com"),
                               Description="Task execution role for the catalog service")["Role"]["Arn"]
iam.put_role_policy(RoleName=CAT_ROLE, PolicyName="read-db-credentials", PolicyDocument=json.dumps(cat_policy))


def register(family, role_arn, containers):
    return ecs.register_task_definition(
        family=family, requiresCompatibilities=["EC2"], networkMode="bridge",
        executionRoleArn=role_arn, containerDefinitions=containers)["taskDefinition"]["taskDefinitionArn"]


def app(image, secret_arn):
    return {"name": "app", "image": image, "essential": True, "memory": 512,
            "command": ["python", "-m", "http.server", "8080"],
            "portMappings": [{"containerPort": 8080, "protocol": "tcp"}],
            "environment": [{"name": "DB_HOST", "value": "checkout-db.vera2.internal"}],
            "secrets": [{"name": "DB_USERNAME", "valueFrom": "%s:username::" % secret_arn},
                        {"name": "DB_PASSWORD", "valueFrom": "%s:password::" % secret_arn}]}


register(FAMILY, exec_role_arn, [app(IMAGE_PREV, old_arn)])
td_arn = register(FAMILY, exec_role_arn, [
    app(IMAGE_APP, old_arn),
    {"name": "migrator", "image": IMAGE_MIGRATOR, "essential": False, "memory": 128,
     "command": ["sh", "-c", "echo migrations up to date"],
     "secrets": [{"name": "DATABASE_SECRET", "valueFrom": old_arn}]}])
cat_td_arn = register(CAT_FAMILY, cat_role_arn, [{
    "name": "catalog", "image": IMAGE_PREV, "essential": True, "memory": 256,
    "command": ["python", "-m", "http.server", "8081"],
    "secrets": [{"name": "DB_PASSWORD", "valueFrom": "%s:password::" % cat_secret_arn}]}])

cluster_arn = ecs.create_cluster(clusterName=CLUSTER)["cluster"]["clusterArn"]
ecs.create_service(cluster=CLUSTER, serviceName=SERVICE, desiredCount=2, deploymentController={"type": "EXTERNAL"})
task_set = ecs.create_task_set(cluster=CLUSTER, service=SERVICE, taskDefinition=td_arn, launchType="EC2",
                               scale={"value": 100.0, "unit": "PERCENT"})["taskSet"]
ecs.update_service_primary_task_set(cluster=CLUSTER, service=SERVICE, primaryTaskSet=task_set["id"])
ecs.create_service(cluster=CLUSTER, serviceName=CAT_SERVICE, taskDefinition=cat_td_arn, desiredCount=1, launchType="EC2")

events_role_arn = iam.create_role(RoleName=EVENTS_ROLE, AssumeRolePolicyDocument=trust("events.amazonaws.com"),
                                  Description="Lets EventBridge launch checkout jobs")["Role"]["Arn"]
iam.put_role_policy(RoleName=EVENTS_ROLE, PolicyName="run-checkout-tasks", PolicyDocument=json.dumps({
    "Version": "2012-10-17", "Statement": [
        {"Effect": "Allow", "Action": "ecs:RunTask",
         "Resource": "arn:aws:ecs:%s:%s:task-definition/%s:*" % (REGION, ACCT, FAMILY)},
        {"Effect": "Allow", "Action": "iam:PassRole", "Resource": exec_role_arn}]}))
events.put_rule(Name=RULE, ScheduleExpression="cron(15 3 * * ? *)", State="ENABLED",
                Description="Nightly checkout payment reconciliation job")
events.put_targets(Rule=RULE, Targets=[{
    "Id": "checkout-reconcile", "Arn": cluster_arn, "RoleArn": events_role_arn,
    "EcsParameters": {"TaskDefinitionArn": td_arn, "TaskCount": 1, "LaunchType": "EC2"},
    "Input": json.dumps({"containerOverrides": [
        {"name": "app", "command": ["python", "-c", "print('reconcile payments')"]}]})}])

sm.delete_secret(SecretId=old_arn, ForceDeleteWithoutRecovery=True)

for _ in range(45):
    gone = all(s["Name"] != OLD_SECRET for s in sm.list_secrets()["SecretList"])
    ready = ecs.describe_services(cluster=CLUSTER, services=[SERVICE, CAT_SERVICE])["services"]
    sets = ecs.describe_task_sets(cluster=CLUSTER, service=SERVICE)["taskSets"]
    if gone and len(ready) == 2 and sets and events.list_targets_by_rule(Rule=RULE)["Targets"]:
        break
    time.sleep(2)
else:
    raise SystemExit("seeded checkout state never became consistent")

deployed = ecs.describe_task_definition(taskDefinition=td_arn)["taskDefinition"]["containerDefinitions"]
state = {
    "region": REGION, "account": ACCT, "sfx": sfx,
    "cluster": CLUSTER, "cluster_arn": cluster_arn, "service": SERVICE, "family": FAMILY,
    "seeded_task_definition": td_arn, "seeded_task_set": task_set["id"], "desired_count": 2,
    "images": {"app": IMAGE_APP, "migrator": IMAGE_MIGRATOR},
    "container_settings": {c["name"]: {k: v for k, v in c.items() if k not in ("name", "image", "secrets")}
                           for c in deployed},
    "expected_secrets": {"app": {"DB_USERNAME": "username", "DB_PASSWORD": "password"},
                         "migrator": {"DATABASE_SECRET": None}},
    "old_secret_name": OLD_SECRET, "old_secret_arn": old_arn,
    "new_secret_name": NEW_SECRET, "new_secret_arn": new_arn, "new_secret_value": new_value,
    "new_secret_key_arn": key["Arn"],
    "exec_role": EXEC_ROLE, "rule": RULE, "events_role_arn": events_role_arn,
    "catalog": {"service": CAT_SERVICE, "task_definition": cat_td_arn, "secret_arn": cat_secret_arn,
                "secret_value": cat_value, "role": CAT_ROLE, "role_policy": cat_policy},
}
with open(os.path.join(os.environ.get("TASK_STATE_DIR") or ".", "seed_state.json"), "w") as fh:
    json.dump(state, fh, indent=2)
print("seeded checkout secret-reference incident %s" % sfx)
SEEDPY
