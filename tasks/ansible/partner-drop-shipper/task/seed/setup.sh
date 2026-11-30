#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): finance's export server on
# exp-1 and the gateway team's gw-1 with their rsync daemons, the team repo at its start revision, the first
# shipments, drop-1's rebuild (its working folder lost, then every file shipped again), the team's hand-added keys,
# checks that the seed is the world the ticket finds, and a clean journal. FLEET_INVENTORY and the known hosts come
# from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/history.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
