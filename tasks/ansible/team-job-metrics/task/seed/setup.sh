#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the teams' drop host on drop-1,
# the team repo's site.yml at its start revision on our hosts, then the team's hand-added keys, the drop host closed to
# every key but the grader's, a seed-integrity check and a clean journal. FLEET_INVENTORY, FLEET_KEY, FLEET_USER_KEYS
# and the known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
