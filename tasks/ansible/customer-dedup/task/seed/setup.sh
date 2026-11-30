#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the hand-made state the hosts
# had before the directory repo managed them (PostgreSQL, the primary's master customer list and last night's feed
# export), the team repo at its start revision, then the team's hand-added keys, a seed-integrity check and a clean
# journal. FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
