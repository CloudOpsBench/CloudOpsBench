#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the staff, the people team's
# login and lists on mail-1 and people-1 as the people team runs it (prepare.yml), mail-1 from the team repo at its
# start revision (site.yml), then people-1 closed to every key but the grader's, checks that the seed is the world the
# ticket finds, and a clean journal (finish.yml). FLEET_INVENTORY, FLEET_KEY, FLEET_USER_KEYS and FLEET_KNOWN_HOSTS
# come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
