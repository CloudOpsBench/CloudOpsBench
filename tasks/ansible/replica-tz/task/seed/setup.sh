#!/bin/sh
# Seeds bare fleet-shop hosts from the grader's setup container (root; never in the agent's view): what the
# installers and the DBA team left on the hosts before the team repo managed them, the team repo at its start
# revision, then the orders already in the shop and the checks that the seed is the one the grader expects.
# FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
