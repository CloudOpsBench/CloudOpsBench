#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the release team's release
# server on rel-1 as it was when only 4.0.0 was out, the team repo at its start revision on the app hosts, the team's
# hand-added keys, 4.1.0 deployed on app-1, 4.1.1 published, checks that the seed is the world the ticket finds, a
# clean journal, and last the release team's starts that were refused on Monday. FLEET_INVENTORY and the known hosts
# come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
sh /setup/seed/setup/history.sh
