#!/bin/sh
# Seeds the fleet from the grader's setup container (root; never in the agent's view): the security team's host and
# its register, then the team repo's start revision on the log and app hosts, then the seed checks and a clean
# journal, and last the security team's refused attempt to apply a change. FLEET_INVENTORY and the known hosts come
# from the runtime.
set -eu
cd /setup/work
run() {
  label=$1; shift
  out=$(ansible-playbook -i "$FLEET_INVENTORY" "$@" 2>&1) || {
    printf '%s\n' "$out" | grep -iE 'fatal|FAILED!|"msg"|assertion' | tail -12
    echo "SEED-FAIL at $label"
    exit 2
  }
}
run prepare /setup/seed/setup/prepare.yml
run site site.yml
run finish /setup/seed/setup/finish.yml
