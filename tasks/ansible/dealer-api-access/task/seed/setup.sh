#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the team repo at its start
# revision on every host, then the dealer desk's register host and the test callers, the team's hand-added keys, a
# check that the seed is the world the ticket finds, and a clean journal. FLEET_INVENTORY and the known hosts come
# from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
