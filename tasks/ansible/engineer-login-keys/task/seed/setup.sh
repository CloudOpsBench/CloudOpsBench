#!/bin/sh
# Seeds the world from the grader's setup container (root; never in the agent's view): the access team's sec-1 with the
# register of engineers and their key files and the small web service that serves them, the team repo converged on the
# application hosts, what happened since May (the sync set up by hand on app-1, an engineer who left, one who sent a new
# key file), the team's hand-added keys, checks that the seed is the world the ticket finds, and a clean journal.
# FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/history.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
