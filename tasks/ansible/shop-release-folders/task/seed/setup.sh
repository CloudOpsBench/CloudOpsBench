#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the release team's server on
# rel-1 with releases 3.4.0, 3.4.1, 3.4.1+build.2 and 3.5.0, the team repo at its start revision on the app hosts (it puts 3.4.0 live
# over /srv/shop/current), the customers' documents, checks that the seed is the world the ticket describes, and a
# clean journal. FLEET_INVENTORY and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
