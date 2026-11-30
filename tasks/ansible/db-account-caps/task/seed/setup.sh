#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the database team's
# register host and the application hosts, the team repo at its start revision on the database hosts (which
# installs MariaDB and applies the register), then the team's hand-added keys, the other teams' hosts closed
# to the data platform, a seed-integrity check and a clean journal. FLEET_INVENTORY, FLEET_KEY and the known
# hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
