#!/bin/sh
# Fault step on edge-1 (root), after the register step: the scheduler's last sync run in this world, so the access list
# is the one the ticket finds -- brightway (offboarded) still admitted from d-2, acme (active) admitted from d-1. The
# step fails the world when the seed's sync does not show that.
set -eu
d1=$(getent ahostsv4 d-1 | awk 'NR == 1 { print $1 }')
d2=$(getent ahostsv4 d-2 | awk 'NR == 1 { print $1 }')
if [ -z "$d1" ] || [ -z "$d2" ]; then
  echo "edge-1 cannot resolve d-1 or d-2" >&2
  exit 1
fi
# The desk's web service starts with its host; wait until it serves this world's register.
i=0
while :; do
  reg=$(curl -s --max-time 5 http://desk-1/register/dealers.csv || true)
  case "$reg" in
    *"brightway,Brightway Ltd,$d2,offboarded"*) break ;;
  esac
  i=$((i + 1))
  if [ "$i" -ge 30 ]; then
    echo "edge-1: desk-1 does not serve this world's register" >&2
    exit 1
  fi
  sleep 1
done
systemctl start dealer-sync.service
for a in "$d1" "$d2"; do
  if ! grep -qxF "allow $a;" /var/lib/dealer-sync/access.conf; then
    echo "edge-1: $a is not in the access list after the sync" >&2
    exit 1
  fi
done
