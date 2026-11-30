#!/bin/sh
# Builds the seed from the grader's setup container, as root and out of the agent's view: the release operations account
# (prepare.yml), the team repository at its start revision on app-1, then finish.yml: the platform's JVM settings, the
# other teams' webapps as their release pipeline deployed them, checks that app-1 is the world the ticket finds, a check
# that nothing in /work names how Tomcat starts, and an empty journal. The runtime provides FLEET_INVENTORY, FLEET_KEY,
# FLEET_USER_KEYS and the known hosts.
set -eu
cd /setup/work
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/prepare.yml
ansible-playbook -i "$FLEET_INVENTORY" site.yml
ansible-playbook -i "$FLEET_INVENTORY" /setup/seed/setup/finish.yml
