#!/bin/sh
# Seeds bare fleet-shop hosts from the grader's setup container (root; never in the agent's view):
# the hand-made state the old hosts had before the team's roles managed it, the team repo at its start
# revision, then the data already in the shop. FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
