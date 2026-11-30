#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): Varga's host with its rsync
# module, rsync on the web hosts, the team repo at its start revision, the web hosts' month-old hand copy, the module
# brought to today's state, supplier-1 closed to every key but the grader's, checks that the seed is the world the
# ticket finds, and a clean journal. FLEET_INVENTORY, FLEET_KEY and the known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
