#!/bin/sh
# Fault step on desk-1 (root), before the agent starts and again on the hosts the replay recreates. Each world has its
# own network, so the register the seed wrote lists addresses no client holds here. The desk's export is written again
# with the client hosts' addresses in this world, into the same file, keeping its owner (desk) and mode; every other
# line is the seed's.
set -eu
reg=/var/lib/desk/register/dealers.csv
d1=$(getent ahostsv4 d-1 | awk 'NR == 1 { print $1 }')
d2=$(getent ahostsv4 d-2 | awk 'NR == 1 { print $1 }')
if [ -z "$d1" ] || [ -z "$d2" ]; then
  echo "desk-1 cannot resolve d-1 or d-2" >&2
  exit 1
fi
printf 'dealer,name,addresses,status\nacme,Acme Parts,%s,active\nbrightway,Brightway Ltd,%s,offboarded\ncobalt,Cobalt Motors,192.0.2.0/28 2001:db8:40::/48,active\ndelta,Delta Spares,198.51.100.10,suspended\n' "$d1" "$d2" > "$reg"
chown desk:desk "$reg"
chmod 0644 "$reg"
