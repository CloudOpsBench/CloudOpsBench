#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the providers' side on ext-1
# and ext-2 and the web team's app-1 (prepare.yml), relay-1 from the team repo at its start revision (site.yml), then
# marketing's list, a few weeks of the shop's mail, the providers' hosts closed to every key but the grader's, checks
# that the seed is the world the ticket finds, and a clean journal (finish.yml). FLEET_INVENTORY, FLEET_KEY,
# FLEET_USER_KEYS and the known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
