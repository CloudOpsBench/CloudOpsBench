#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the platform team's register
# on reg-1 and the shop's apps on app-1 and app-2 (prepare.yml), the team repo at its start revision on the edge hosts,
# then the team's hand-added keys, checks that the seed is the world the ticket finds, the other teams' hosts closed
# to every key but the grader's, and a clean journal (finish.yml). FLEET_INVENTORY, FLEET_KEY, FLEET_USER_KEYS and the
# known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
