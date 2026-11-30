#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the capacity team's register on
# cap-1 and the app team's backends on the app hosts, the team repo at its start revision, then the month's history
# (the team's hand-added keys, a drain on 16 October and Bob's run of the playbook on 17 October, a change on 20
# October and his run on 21 October), a check that the seed is the world the ticket finds, and a clean journal.
# FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/drain.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/reweight.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
