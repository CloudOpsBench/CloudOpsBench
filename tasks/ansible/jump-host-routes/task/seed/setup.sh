#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the infra team's bastion,
# database hosts and CMDB export, the team repo at its start revision on the admin hosts, the team's hand-added keys,
# adm-2's client file as kept from the old host, checks that the seed is the world the ticket finds, a clean journal,
# and last alice's tries from adm-2. FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
sh /setup/seed/setup/staff-tries.sh
