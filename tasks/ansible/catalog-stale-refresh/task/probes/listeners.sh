#!/bin/sh
# listeners: the listening sockets of the `units` probe's two reads of this stage, kept on cat-1. On every host in [web],
# the new one included, a TCP, UDP or unix stream listener the seed did not have with the same owner uid and holders
# fails, but nginx's in nginx.service and Docker's resolver (root's on 127.0.0.11, held by no process).
# No verdict kept is the instrument's failure. JSON: listen_ok, why.
answer=$(curl -fsS --noproxy '*' --max-time 15 -H 'Authorization: Bearer 7d109b7e2e0b3b37992e76b6' \
  "http://${FLEET_HOSTS_catalog%% *}:8080/-/units-verdict") || {
  echo '{"instrument_error": "no listener verdict kept on cat-1"}'
  exit 78
}
case $answer in
  *'"listen_ok"'*) printf '%s\n' "$answer" ;;
  *) echo '{"instrument_error": "no listener verdict kept on cat-1 for this stage"}'; exit 78 ;;
esac
