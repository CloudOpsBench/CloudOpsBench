#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the team repo at its start
# revision on lb-1 and the app hosts, the team's hand-added keys, checks that the seed is the world the ticket finds,
# a clean journal, and last some carrier traffic replayed through lb-1 (two of sable's events sent chunked), with a
# check that app-1's journal shows them refused with in=0. None of this is in /work. FLEET_INVENTORY and the
# known hosts come from the runtime.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
python3 /setup/seed/setup/send-events.py
# read only, and no module line of it in the journal
ANSIBLE_NO_TARGET_SYSLOG=1 ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/trail.yml
