#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the security team's sec-1 with
# its web server and first partner list, the API team's partner API on app-1, the team repo at its start revision,
# the security team's change of 9 October that the sync refused, the team's hand-added keys, checks that the seed is
# the world the ticket finds, and a clean journal. FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/history.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
