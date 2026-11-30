#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the platform team's register
# and the security team's resolver base on reg-1 and the resolvers (prepare.yml), the team repo at its start revision
# (site.yml), then the resolvers' trust anchor pinned to the signed zone (resolvers.yml), the teams' hand-added keys,
# a seed-integrity check and a clean journal (finish.yml), and last the platform team's tries on ns-1. FLEET_INVENTORY
# and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/resolvers.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
sh /setup/seed/setup/platform-tries.sh
