#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the stock team's service and the
# grader's own login on stock-1 (prepare.yml), the team repo's site.yml at its start revision on lb-1 and the web hosts,
# then what was done by hand (the team's second keys, stock-1 closed to every key but the grader's), checks that the
# seed is the world the ticket finds, and a clean journal (finish.yml). FLEET_INVENTORY, FLEET_KEY, FLEET_USER_KEYS and
# the known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
