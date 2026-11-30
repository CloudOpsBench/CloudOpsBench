# CloudOpsBench

[![Tasks: 75](https://img.shields.io/badge/tasks-75-blue)](#tasks)
![Cloud: AWS](https://img.shields.io/badge/cloud-AWS-FF9900)
![Fleet: Ansible](https://img.shields.io/badge/fleet-Ansible-EE0000)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache_2.0-blue.svg)](LICENSE)

CloudOpsBench tests whether AI agents can handle cloud operations: fix broken services,
remove unused resources, and tighten access without disrupting other workloads.

The suite has two tracks, scored separately:

- **AWS:** 45 tasks. Each comes with a setup script, instructions for the agent, automated
  checks, and a reference solution. The task logic and checks stay the same whether you use
  an emulator or AWS.
- **Ansible:** 30 tasks on a small fleet of Debian 12 servers that the agent manages with
  Ansible from a control node. Each comes with the ticket, the fleet's seed, the grader's
  probes, a reference fix, and wrong fixes the grader must refuse. See
  [Ansible fleet tasks](docs/ansible-tasks.md).

## Get started

### Browse and validate the tasks

Requires Git and Python 3.11+:

```bash
git clone https://github.com/CloudOpsBench/CloudOpsBench.git
cd CloudOpsBench
python3 scripts/validate.py
```

This checks task structure; it does not run agents or create cloud resources.

### Choose an environment

Tasks are designed to run against an AWS emulator such as **Vera** or a **real AWS account**,
using the same setup scripts and checks. This repository provides the tasks; you supply
an execution harness to run setup, the agent, and grading in your chosen environment.
See the [lifecycle contract](docs/seeded-tasks.md) for integration details.

For real AWS, use an isolated test account with scoped credentials and clean up resources
after each run. Tasks can modify or delete resources and incur AWS charges.
Never supply real AWS credentials to emulator containers.

## Tasks

### AWS

The AWS track holds 45 tasks:

| Task | Objective |
|---|---|
| [`aws/clean-up-pricing-experiment`](tasks/aws/clean-up-pricing-experiment/instruction.md) | Remove a finished pricing experiment, including the query results it left in a shared bucket |
| [`aws/consolidate-directory-bucket-into-shared-bucket`](tasks/aws/consolidate-directory-bucket-into-shared-bucket/instruction.md) | Consolidate the dataset in a vera2 S3 Express One Zone directory bucket into the shared general-purpose bucket under the same keys and leave the directory bucket empty |
| [`aws/consolidate-pilot-bucket-into-shared-bucket`](tasks/aws/consolidate-pilot-bucket-into-shared-bucket/instruction.md) | Move a pilot dataset from its S3 bucket into the team's shared bucket under the same keys and leave the source bucket empty |
| [`aws/decommission-analytics-environment`](tasks/aws/decommission-analytics-environment/instruction.md) | Tear down a finished analytics environment by removing every resource named with its prefix |
| [`aws/decommission-customer-portal`](tasks/aws/decommission-customer-portal/instruction.md) | Remove everything belonging to the retired customer portal from the account while keeping the billing workload intact |
| [`aws/decommission-data-pipeline`](tasks/aws/decommission-data-pipeline/instruction.md) | Fully decommission the deprecated adt- data pipeline by removing every resource that carries its name prefix |
| [`aws/decommission-event-driven-workload`](tasks/aws/decommission-event-driven-workload/instruction.md) | Fully dismantle the retired `aeb-<region>` event-driven workload so that no resource with that prefix remains anywhere |
| [`aws/delete-decommissioned-s3-buckets`](tasks/aws/delete-decommissioned-s3-buckets/instruction.md) | Delete every vera2 S3 bucket in us-east-1 as part of decommissioning the project |
| [`aws/delete-pilot-ebs-volumes`](tasks/aws/delete-pilot-ebs-volumes/instruction.md) | Delete the retired vera2 pilot's EBS volumes and leave other teams' volumes alone |
| [`aws/delete-pilot-images`](tasks/aws/delete-pilot-images/instruction.md) | Delete the finished vera2 pilot's images so that no vera2- image remains in the account |
| [`aws/delete-project-acm-certificates`](tasks/aws/delete-project-acm-certificates/instruction.md) | Delete every vera2 ACM certificate in us-east-1 as part of decommissioning the project |
| [`aws/delete-project-queues`](tasks/aws/delete-project-queues/instruction.md) | Delete every queue belonging to the retired vera2 project so that no vera2- queue remains in the account |
| [`aws/delete-scratch-s3-buckets`](tasks/aws/delete-scratch-s3-buckets/instruction.md) | Empty and delete every vera2 S3 bucket in us-east-1 as part of shutting down the project |
| [`aws/deregister-pilot-machine-images`](tasks/aws/deregister-pilot-machine-images/instruction.md) | Deregister the retired vera2 pilot's machine images, leave other teams' images untouched, and report which images were deregistered |
| [`aws/disable-alarm-actions-for-maintenance`](tasks/aws/disable-alarm-actions-for-maintenance/instruction.md) | Disable alarm actions on all vera2 CloudWatch alarms ahead of a maintenance window |
| [`aws/enable-efs-automatic-backups`](tasks/aws/enable-efs-automatic-backups/instruction.md) | Enable automatic backups on the vera2 EFS file systems |
| [`aws/enable-tagged-eventbridge-rules`](tasks/aws/enable-tagged-eventbridge-rules/instruction.md) | Enable every EventBridge rule tagged App=intake and leave all other rules as they are |
| [`aws/finish-telemetry-archive-cutover`](tasks/aws/finish-telemetry-archive-cutover/instruction.md) | Finish a half-landed archive cutover so nothing writes to the retired bucket |
| [`aws/fix-cross-vpc-database-connectivity`](tasks/aws/fix-cross-vpc-database-connectivity/instruction.md) | Fix app servers in prod-vpc timing out when connecting to the database in shared-vpc |
| [`aws/lower-order-error-alarm-threshold`](tasks/aws/lower-order-error-alarm-threshold/instruction.md) | Lower a CloudWatch order-error alarm's threshold from 1000 to 100 so it pages on-call earlier |
| [`aws/promote-lambda-live-alias`](tasks/aws/promote-lambda-live-alias/instruction.md) | Roll out a Lambda build while preserving its consumer |
| [`aws/purge-pilot-data-from-bucket`](tasks/aws/purge-pilot-data-from-bucket/instruction.md) | Delete the vera2 pilot's data from its S3 bucket while leaving the bucket itself in place |
| [`aws/reconnect-tagged-alarms-to-sns-topic`](tasks/aws/reconnect-tagged-alarms-to-sns-topic/instruction.md) | Wire tagged CloudWatch alarms back to their SNS notification topic |
| [`aws/remove-deleted-role-references`](tasks/aws/remove-deleted-role-references/instruction.md) | Stop anything in the account from naming a deleted IAM role, without re-creating the role |
| [`aws/remove-external-access-from-resource-policies`](tasks/aws/remove-external-access-from-resource-policies/instruction.md) | Remove access granted to principals outside the account from the resource-based policies of every vera2 resource in us-east-1 |
| [`aws/repair-batch-settlement-workflow`](tasks/aws/repair-batch-settlement-workflow/instruction.md) | Repair the batch-settlement Step Functions workflow in place, publish two repaired versions, and route the live and audit aliases to different repaired versions |
| [`aws/repair-dynamodb-stream-poison-pill-consumer`](tasks/aws/repair-dynamodb-stream-poison-pill-consumer/instruction.md) | Repair a revisioned DynamoDB Streams consumer with atomic projection/receipts and all-or-none cross-entity transaction envelopes |
| [`aws/repair-evidence-event-routing`](tasks/aws/repair-evidence-event-routing/instruction.md) | Repair a compliance evidence pipeline that has silently captured nothing, across every source that feeds it |
| [`aws/repair-lambda-canary-rollback-guardrail`](tasks/aws/repair-lambda-canary-rollback-guardrail/instruction.md) | Repair a Lambda canary deployment guardrail in place so the live alias, CodeDeploy deployment group, error alarm, and CodeDeploy role match the required secure rollback profile |
| [`aws/repair-urgent-order-alert-delivery`](tasks/aws/repair-urgent-order-alert-delivery/instruction.md) | Find and fix every reason urgent order events published to an SNS topic are not reaching the on-call SQS queue |
| [`aws/repoint-checkout-database-endpoint`](tasks/aws/repoint-checkout-database-endpoint/instruction.md) | Update the Parameter Store configuration so the vera2 checkout service uses the new database endpoint |
| [`aws/restore-audit-log-relay-coverage`](tasks/aws/restore-audit-log-relay-coverage/instruction.md) | Restore full audit relay coverage across a fleet of application log groups |
| [`aws/restore-backup-plan-coverage`](tasks/aws/restore-backup-plan-coverage/instruction.md) | Restore AWS Backup plan coverage for a tagged resource fleet that has no recovery points, while ensuring the plan does not back up its scratch bucket |
| [`aws/restore-dynamodb-write-autoscaling`](tasks/aws/restore-dynamodb-write-autoscaling/instruction.md) | Fix a provisioned DynamoDB table whose write capacity is stuck at 2 so that it auto-scales between 2 and 10 going forward |
| [`aws/restore-ecr-image-scan-coverage`](tasks/aws/restore-ecr-image-scan-coverage/instruction.md) | Restore vulnerability scanning coverage across a container registry |
| [`aws/restore-encrypted-bucket-read-access`](tasks/aws/restore-encrypted-bucket-read-access/instruction.md) | Diagnose why an application role gets AccessDenied reading the reports data bucket and restore its read access within the security team's constraints |
| [`aws/restrict-vendor-session-table-access`](tasks/aws/restrict-vendor-session-table-access/instruction.md) | Cut an external vendor's sessions off from a reclassified DynamoDB table across every integration path |
| [`aws/retire-shared-automation-role`](tasks/aws/retire-shared-automation-role/instruction.md) | Migrate everything that operates through a legacy shared automation role onto its replacement role, remove every remaining reference to the legacy role, and delete it |
| [`aws/revoke-external-access-metrics-collector`](tasks/aws/revoke-external-access-metrics-collector/instruction.md) | Find every vera2 resource that parties outside the account can reach and narrow each one so that only the account retains access |
| [`aws/revoke-external-access-subsidiary-workspace`](tasks/aws/revoke-external-access-subsidiary-workspace/instruction.md) | Close every remaining outside-the-account share left behind by a subsidiary workspace |
| [`aws/revoke-external-access-trial-integration`](tasks/aws/revoke-external-access-trial-integration/instruction.md) | Find every resource of a trial integration being retired that is reachable from outside the account and restrict it to the account |
| [`aws/rotate-exposed-webhook-signing-key`](tasks/aws/rotate-exposed-webhook-signing-key/instruction.md) | Replace an exposed vendor webhook signing key and stop the old value resolving anywhere |
| [`aws/route-meter-exports-to-analytics-table`](tasks/aws/route-meter-exports-to-analytics-table/instruction.md) | Route every meter interval exporter into the dataset the analytics table reads |
| [`aws/tighten-kinesis-resource-policy`](tasks/aws/tighten-kinesis-resource-policy/instruction.md) | Restrict stream access while preserving legitimate producer/consumer access |
| [`aws/tighten-sqs-redrive-allow-policy`](tasks/aws/tighten-sqs-redrive-allow-policy/instruction.md) | Restrict dead-letter queue sources without breaking existing dependencies |

Three tasks (`promote-lambda-live-alias`, `tighten-kinesis-resource-policy`,
`tighten-sqs-redrive-allow-policy`) use Terraform. They require the platform to provide
`AGENT_WORKSPACE`, Terraform, and an offline provider mirror.

Setup, grader, and solution scripts were imported without behavioral changes. Source import
and static validity do not imply that a task is executable end-to-end: the 42 most recently
added tasks have not yet been run with oracle and negative controls. Two tasks ship an
`environment/lifecycle/assets/agent_policy.json` describing restricted agent permissions,
which the runner does not currently apply.

### Ansible

The Ansible track holds 30 tasks. Each link opens the ticket the agent gets:

| Task | Objective |
|---|---|
| [`ansible/alert-mute-restart`](tasks/ansible/alert-mute-restart/task/prompt.txt) | Keep what Alertmanager already paged, silenced or muted quiet across its restarts, while new alerts still page within five minutes |
| [`ansible/carrier-status-hooks`](tasks/ansible/carrier-status-hooks/task/prompt.txt) | Make every validly signed carrier event reach the inbox of the app host that answered, on every app host a new one included, with bad signatures refused and the rotated carrier taken again |
| [`ansible/catalog-stale-refresh`](tasks/ansible/catalog-stale-refresh/task/prompt.txt) | Give customers the cached catalog page at once during a rebuild, and let the cache refresh itself |
| [`ansible/catalogue-data-move`](tasks/ansible/catalogue-data-move/task/prompt.txt) | Move the catalogues to /data on every web host, a new one included, with the addresses as they were and the platform team's media-sync, untouched, still following the content team's export |
| [`ansible/customer-dedup`](tasks/ansible/customer-dedup/task/prompt.txt) | Build the customer directory so each customer is stored once and a name lookup returns that one record |
| [`ansible/customer-erasure`](tasks/ansible/customer-erasure/task/prompt.txt) | Carry out Legal's erasure requests on every host, in every form the hosts hold a customer, and leave every other customer's data exactly as it was |
| [`ansible/db-account-caps`](tasks/ansible/db-account-caps/task/prompt.txt) | Keep every application's database sessions bounded by the access register on every database host, a new one included, across the changes the database team makes after you stop |
| [`ansible/dealer-api-access`](tasks/ansible/dealer-api-access/task/prompt.txt) | Keep the dealer stock-API edge admitting exactly the active dealers from the desk's register, over rebuilds and a new edge host |
| [`ansible/edge-cipher-policy`](tasks/ansible/edge-cipher-policy/task/prompt.txt) | Make every edge host offer partners exactly the security team's TLS 1.2 cipher suites, and apply each later change of their list the security team's way |
| [`ansible/engineer-login-keys`](tasks/ansible/engineer-login-keys/task/prompt.txt) | Make every application host's engineer accounts match the access team's register after each scheduled run, as engineers join, change keys and leave |
| [`ansible/host-onboarding`](tasks/ansible/host-onboarding/task/prompt.txt) | Serve every registered host name from the shop's signed primary, and make a newly onboarded host resolve through every security-team resolver within ten seconds |
| [`ansible/jump-host-routes`](tasks/ansible/jump-host-routes/task/prompt.txt) | Make staff reach every CMDB host by name through its bastion from every admin host, and keep the infra team's sync applying CMDB changes at once |
| [`ansible/log-alert-rules`](tasks/ansible/log-alert-rules/task/prompt.txt) | Make every app host's lines reach the central log host and raise the security team's alerts, and keep the team's start of the sync applying register changes at once |
| [`ansible/mail-suppression-list`](tasks/ansible/mail-suppression-list/task/prompt.txt) | Make relay-1 put every address that no longer exists on the suppression list within five minutes, exactly as sent, and never an address whose mailbox is full or whose provider is busy or down, without contacting the customers' providers |
| [`ansible/partner-drop-shipper`](tasks/ansible/partner-drop-shipper/task/prompt.txt) | Make the partner drop ship each file exactly once across rebuilds and new drop hosts, keep each day's archive complete, and ship to new partners unchanged |
| [`ansible/payout-confusable`](tasks/ansible/payout-confusable/task/prompt.txt) | Build the vendor payout register so each vendor is paid once, even when the same payee appears twice in look-alike spellings |
| [`ansible/people-group-mail`](tasks/ansible/people-group-mail/task/prompt.txt) | Make mail to sre@shop.test reach whoever is on the people team's SRE list on mail-1, also after their sync from people-1 rewrites it |
| [`ansible/pool-headroom`](tasks/ansible/pool-headroom/task/prompt.txt) | Give every web host a pool of 12 database connections without failing requests |
| [`ansible/replica-tz`](tasks/ansible/replica-tz/task/prompt.txt) | Give reporting its own MariaDB replicas of the shop database, on db-2 and on any new host in db_replica |
| [`ansible/shop-edge-cache`](tasks/ansible/shop-edge-cache/task/prompt.txt) | Serve every app in the platform team's register through every edge cache by its URL prefix, apps added later included, and keep each response only as long as its app's HTTP caching headers allow |
| [`ansible/shop-edge-upstreams`](tasks/ansible/shop-edge-upstreams/task/prompt.txt) | Serve every section of the shop from its pool as the capacity register has it, on every edge host, with drains and register changes applied within a minute |
| [`ansible/shop-order-hangs`](tasks/ansible/shop-order-hangs/task/prompt.txt) | Cut an order request that has run 30 s on every web host while other customers stay served, under the capacity team's sizing as it is and as they change it before a sale |
| [`ansible/shop-release-folders`](tasks/ansible/shop-release-folders/task/prompt.txt) | Give the shop's app hosts one folder per release with a current link and a rollback, keeping every customer document available through each deploy and rollback while the release team's code runs as shipped |
| [`ansible/shop-tomcat-recovery`](tasks/ansible/shop-tomcat-recovery/task/prompt.txt) | Make the shop serve again within 20 s whenever it dies on app-1, however it dies, and stay down when on-call stops it, in a Tomcat that other teams deploy their webapps into whenever they need to |
| [`ansible/site-event-forward`](tasks/ansible/site-event-forward/task/prompt.txt) | Forward every event from each warehouse site's RabbitMQ broker to the central broker, across restarts and for sites added later, with nothing lost and nothing out of order |
| [`ansible/supplier-line-mirror`](tasks/ansible/supplier-line-mirror/task/prompt.txt) | Keep /srv/catalog on every web host, a new one included, the way Varga publishes it, a withdrawn line gone and a line Varga still publishes kept while it is rebuilt |
| [`ansible/team-alert-rules`](tasks/ansible/team-alert-rules/task/prompt.txt) | Evaluate every alert rule in every team's file on every monitoring host, and deliver each alert to its team, with the teams' commits taking effect within two minutes |
| [`ansible/team-job-metrics`](tasks/ansible/team-job-metrics/task/prompt.txt) | Make every node_exporter host serve every sample of every listed team's current job metrics file within two minutes of the team writing it, retire the teams the drop host no longer lists, and keep node_exporter's own metrics |
| [`ansible/team-release-deploys`](tasks/ansible/team-release-deploys/task/prompt.txt) | Make the shop's deploy run as the deploy account on every app host, keep the release team's start deploying the newest release at once, and keep the shop team working in each release as packed for them |
| [`ansible/team-report-mail`](tasks/ansible/team-report-mail/task/prompt.txt) | Deliver every mail the teams' cron jobs and report scripts send on every app host, hosts added later included, to the team's own mailbox on mail-1 as written, and keep mail-1 delivering other systems' SMTP mail |

The tasks, their graders and their solutions were imported unchanged, but for one
architecture-specific path. They have not
yet been validated on the benchmark's own runner: see
[Ansible fleet tasks](docs/ansible-tasks.md#status).

## Execution and grading

The steps below describe the AWS track. An Ansible task is built, run and graded by the
fleet runtime ([Ansible fleet tasks](docs/ansible-tasks.md)); its reward is binary in the
same way.

```text
Canonical task → runner rendering → setup → agent → unchanged grader → reward
```

- **1:** the grader passes.
- **0:** the grader explicitly fails.
- **No valid reward:** setup or verifier execution error.

The execution harness must give setup, the agent, and the grader access to the same
isolated environment. Use dummy credentials for Vera and scoped AWS credentials for a
real AWS account. The [lifecycle contract](docs/seeded-tasks.md) describes the required
state handling and cleanup.

Rendering, Compose configuration, and Harbor metadata were checked for the ten curated
exports. Full Docker/Harbor lifecycle execution and adversarial isolation validation remain
release gates. No benchmark results are implied by those packaging checks.

## Task format

AWS tasks use this Harbor-style lifecycle layout:

```text
tasks/aws/<task-id>/
├── instruction.md
├── task.toml
├── environment/
│   ├── Dockerfile                 # optional tool-image override
│   └── lifecycle/
│       ├── setup.sh
│       ├── teardown.sh            # optional
│       └── assets/                # optional
├── tests/
│   └── check.py
└── solution/
    └── solve.sh
```

Publish the original instructions, setup, grader, assets, and reference solution.
The runner supplies execution scaffolding in a rendered copy: shared runtime dependencies,
startup coordination, endpoint/credential configuration, and the Harbor reward entrypoint.
Do not add emulator-only assertions, fixed dummy resource IDs, or endpoint guards to task
logic. See the [task specification](docs/task-specification.md) and
[lifecycle contract](docs/seeded-tasks.md).

Ansible tasks use the fleet layout, described in [Ansible fleet tasks](docs/ansible-tasks.md):

```text
tasks/ansible/<task-id>/
├── task.toml                      # metadata.runtime = "fleet"
└── task/
    ├── scenario.yaml              # hosts, what is watched, the replay, probes and checks
    ├── prompt.txt                 # the ticket
    ├── probes/                    # the grader's scripts
    ├── seed/                      # setup.sh, its files, and the team repository (work.bundle)
    └── solutions/                 # the reference fix (oracle), other fixes, and cases
```

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md), [creating tasks](docs/creating-tasks.md),
[architecture](docs/architecture.md), and [evaluation](docs/evaluation.md).

Run static checks with Python 3.11+:

```bash
python3 scripts/validate.py
```

Static checks are not execution tests. See the [validation procedure](docs/smoke-test.md)
and [roadmap](docs/roadmap.md). Public content is under the [Apache License 2.0](LICENSE).
