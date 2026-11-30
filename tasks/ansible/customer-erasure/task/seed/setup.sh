#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the team repo at its start
# revision on every host, then the day the ticket starts from (the shop's rows, sessions and carts, the web hosts' logs,
# the sent-mail archive and the reports), the team's hand-added keys, the monitoring key, the seed checks and a clean
# journal. FLEET_INVENTORY, FLEET_USER_KEYS and the known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
