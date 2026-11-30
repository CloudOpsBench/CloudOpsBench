#!/bin/sh
# Seeds the world from the grader's setup container (root; never in the agent's view): the catalog app on cat-1
# (prepare.yml), the team repo converged on the web hosts, then the team's hand-added keys, checks that the seed is the
# world the ticket finds, cat-1 closed to every key but the grader's, and a clean journal (finish.yml). FLEET_INVENTORY,
# FLEET_KEY, FLEET_USER_KEYS and the known hosts come from the runtime.
set -eu
cd /setup/work
GRADER_PUB=$(ssh-keygen -y -f "$FLEET_KEY")
export GRADER_PUB
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
