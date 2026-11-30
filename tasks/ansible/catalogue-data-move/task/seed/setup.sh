#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the content team's host with its
# rsync module and export, the team repo at its start revision on the web hosts, the keys added by hand, files-1 closed
# to every key but the grader's and the content team's, checks that the seed is the world the ticket finds, and a clean
# journal. FLEET_INVENTORY, FLEET_KEY, FLEET_USER_KEYS and the known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
