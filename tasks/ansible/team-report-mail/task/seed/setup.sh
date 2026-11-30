#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the team repo at its start
# revision on mail-1 and the app hosts, then checks that the seed is the world the ticket finds and leaves a clean
# queue and journal (finish.yml). FLEET_INVENTORY, FLEET_KEY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
