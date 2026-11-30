#!/bin/sh
# The reading `stale` kept on cat-1 for this stage, as JSON. No reading kept is the instrument's failure.
answer=$(curl -fsS --noproxy '*' --max-time 15 -H 'Authorization: Bearer 7d109b7e2e0b3b37992e76b6' \
  "http://${FLEET_HOSTS_catalog%% *}:8080/-/record") || {
  echo '{"instrument_error": "no reading kept on cat-1"}'
  exit 78
}
printf '%s\n' "$answer"
