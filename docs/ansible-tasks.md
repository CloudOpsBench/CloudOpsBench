# Ansible fleet tasks

The Ansible track tests whether an agent can change a running fleet through its team's
Ansible repository without breaking what the ticket did not ask for. It is scored apart from
the AWS track: the two tracks never share a pass rate.

## The world

Each trial gets its own small network of Debian 12 servers, as Docker containers running
systemd, with an internal package mirror. The agent works on a control node as an
unprivileged user in `/work`, a clone of the team repository, and reaches every host as
`ops` over SSH with passwordless sudo. The control node reaches the hosts, the mirror and
the model API, and nothing else.

## Layout

```text
tasks/ansible/<task-id>/
├── task.toml
└── task/
    ├── scenario.yaml
    ├── prompt.txt
    ├── probes/
    ├── seed/
    │   ├── setup.sh
    │   ├── setup/
    │   └── work.bundle
    └── solutions/
        ├── cases.yaml or cases.json
        ├── oracle/
        └── <other cases>/
```

| Path | What it holds |
|---|---|
| `task.toml` | The task's name and description, `metadata.runtime = "fleet"`, and the agent's time limit |
| `task/scenario.yaml` | The hosts and groups, what the grader watches on them, the replay, the probes and the checks |
| `task/prompt.txt` | The ticket the agent gets. `{{...}}` placeholders are filled from the scenario |
| `task/probes/` | The grader's scripts. They run outside the agent's reach |
| `task/seed/setup.sh` | Builds the fleet's starting state, with the files under `seed/setup/` |
| `task/seed/work.bundle` | The team repository, as a git bundle, that becomes `/work` |
| `task/solutions/oracle/` | The reference fix |
| `task/solutions/cases.*` | Every fix the grader is checked against: fixes that must score 1 and wrong fixes that must score 0 |

The `task/` folder is the unit the fleet runtime runs. Keep it byte for byte when importing
or moving a task: do not split it into the AWS lifecycle layout.

## How a trial is graded

1. The fleet is built from the seed and the agent gets the ticket.
2. When the agent stops, or its time limit passes, the grader reads the hosts as the agent
   left them and compares them with the seed.
3. The grader then copies `/work` into a new control node and runs the agent's playbook
   itself, twice, against hosts rebuilt from the seed plus, in most tasks, one new
   empty host. A monitor may send requests through the fleet for the whole replay.
4. Every checkpoint must pass for reward 1. A failed checkpoint gives reward 0. A checkpoint
   that could not run, with none failed, gives no reward: an evaluation error, not a failure.

No language model takes part in grading. Each ticket states what the grader checks and
when, so the checks hold no surprise requirement. What a ticket leaves out is the cause the
agent has to find.

## Time limit and effort

`[agent].timeout_sec` is 3600 in every Ansible task. The tasks were selected at a 60-minute
limit and the highest reasoning effort, and should be run that way.

## Status

- The 30 tasks were selected on another machine (arm64): a task was kept when a model
  passed at most 2 of 4 attempts. Because of that selection, pass rates on this track are
  low by construction, except on the tasks whose selection results no longer carry over
  (below), and must not be merged with the AWS track.
- The tasks have not yet been validated on the benchmark's x86_64 runner. Each task's
  cases must be run there first: the reference fix and the other valid fixes must score 1,
  and every wrong fix must score 0.
- The tasks were first published with every private key replaced by a placeholder, which left
  22 of them unable to run. `scripts/rekey_ansible_tasks.py` gave each blanked key a new key
  pair and put its public half wherever the old one stood, the team repository in
  `seed/work.bundle` included. The keys only open the throwaway hosts of a trial.
- `catalog-stale-refresh` pins the SHA-256 of the binaries its checks run. Those were arm64
  hashes. They are now the x86_64 ones of the package versions below, so this task runs only
  on x86_64 with those packages.
- Build the package mirror and the host image from Debian as of 2026-11-07
  (`snapshot.debian.org`, timestamp `20261107T000000Z`), the state the tasks were selected
  on. Later Debian 12 updates change behaviour some tasks depend on: rsync 3.5.0 replaced
  3.2.7 in mid-November, and `catalogue-data-move` does not even seed on it.
- `shop-tomcat-recovery/task/scenario.yaml` differs from the selected version: it named the
  arm64 Java path in a process check. It now matches the Java 17 path of any architecture
  (`java-17-openjdk-*`), which reads the same on arm64.
- Twelve tasks were changed after selection: `carrier-status-hooks`, `customer-dedup`,
  `dealer-api-access`, `edge-cipher-policy`, `engineer-login-keys`, `jump-host-routes`,
  `log-alert-rules`, `payout-confusable`, `people-group-mail`, `shop-edge-upstreams`,
  `supplier-line-mirror` and `team-alert-rules`. Each checks a case that nothing in the selected
  version showed. The starting state now holds a trace of it that the agent can read: a
  service's journal, a note beside the data, an earlier copy of the data, a file's owner, a
  repository's history or a sentence in the README. The summary in each `scenario.yaml` says
  where. The tickets still give the rule only. Some of these tasks' checks were also loosened
  where they could fail a correct fix. `customer-dedup`, `payout-confusable`,
  `shop-edge-upstreams` and `team-alert-rules` now also check that a new host has the team's
  accounts. The results the twelve tasks were selected on do not carry over.
- Four more tasks were changed after selection, where a correct fix could fail, a wrong one could
  pass or the ticket said less than its check. `shop-release-folders`: the release team's list on
  rel-1 now holds a rebuild whose version carries build metadata, the form of version the grader
  deploys, and the ticket has a section on how the work is checked. `shop-tomcat-recovery`: the
  ticket has that section too; whatever a systemd service other than `ssh.service` runs is
  allowed, logs are not compared, and the ticket says where a service's own files must sit.
  `host-onboarding`: the ticket, the README and the zone template name the SOA record's own TTL
  with its timers, the check reads all of them, and the ticket gives the 60 seconds the start of
  the sync may take. The ticket also states that ns-1's answer that a name does not exist keeps a
  TTL of 300 seconds on every record, and a new check reads that answer; a name the register does
  not hold must get no record, an alias included. Before they judge, two probes wait up to 305
  seconds for what a resolver was told before the fix to run out. Nothing new may run on the
  resolvers: an address counts only when the resolver marks its answer as validated, and a
  resolver must still hold after an onboarding what it answered before it. `site-event-forward`:
  a service, timer, path or socket unit of the fix's own may have any name; its ticket and
  starting state are unchanged. In all four the files that each package of the mirror brings were
  measured on a seeded host where the fix is made (an app host, ns-1, the brokers) and are
  admitted there (in the last two all but `/etc/default/locale`, which PAM reads at every SSH
  login); in `host-onboarding` a fix may therefore put PowerDNS, the mirror's other authoritative
  name server, in BIND's place. The results the first three were selected on do not carry over.
- Eleven more tasks now check that a new host has the team's accounts: `catalog-stale-refresh`,
  `customer-erasure`, `db-account-caps`, `dealer-api-access`, `edge-cipher-policy`,
  `engineer-login-keys`, `partner-drop-shipper`, `replica-tz`, `shop-edge-cache`,
  `shop-order-hangs` and `team-job-metrics`. The check changes no ticket and no starting state.
  One pass that `shop-edge-cache` was selected on left those accounts out and does not carry
  over.
- A user's `known_hosts` files are left out of the comparison in every task. Ten tasks read them
  when they were selected.
- Results are comparable only on the same mirror image. Record its digest with every result.
- As with the AWS track, the tasks are public and the runtime that executes official trials
  is operated privately. Static checks (`python3 scripts/validate.py`) do not run a task.
