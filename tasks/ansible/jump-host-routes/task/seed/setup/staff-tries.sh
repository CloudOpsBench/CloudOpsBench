#!/bin/sh
# Last step of the seed, after the journal is cleaned: alice, logged in to adm-2 from her laptop with agent forwarding,
# tries a database host by name the way staff do, and then by its address, as the ticket reports. The seed fails when
# the answers are not the ones the ticket quotes. Grader side only: the key below never reaches /work.
set -eu
ALICE_KEY_B64=LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCOWJlNjVZdW5nc1orOHlRZlIrMkNhZC9vM1Q0RFRRalFWVno1elVibDVXQUFBQUpCaE1yV3BZVEsxCnFRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQjliZTY1WXVuZ3NaKzh5UWZSKzJDYWQvbzNUNERUUWpRVlZ6NXpVYmw1V0EKQUFBRUFlTUlZV3dGMlRxN0x2RzNqRVNTN3YzOUlsb1ZUZ0pzcUZZRFB4REdxVFEzMXQ3cmxpNmVDeG43ekpCOUg3WUpwMworamRQZ05OQ05CVlhQbk5SdVhsWUFBQUFER0ZzYVdObFFHeGhjSFJ2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K
d=$(mktemp -d)
umask 077
printf '%s' "$ALICE_KEY_B64" | base64 -d > "$d/alice"
eval "$(ssh-agent -s -a "$d/agent.sock")" > /dev/null
trap 'kill "$SSH_AGENT_PID" 2>/dev/null || true; rm -rf "$d"' EXIT
ssh-add -q "$d/alice"
rm -f "$d/alice"
out=$(ssh -n -A -T -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
  -o ConnectTimeout=20 alice@adm-2 \
  'ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new db-2.corp.example hostname; echo "name rc=$?"; ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new db-2 hostname; echo "address rc=$?"' 2>&1 || true)
printf '%s\n' "$out"
printf '%s\n' "$out" > "$d/out"
by_name=no
by_address=no
if grep -q 'Could not resolve hostname db-2.corp.example' "$d/out" && grep -qx 'name rc=255' "$d/out"; then by_name=yes; fi
if grep -q 'Permission denied (publickey)' "$d/out" && grep -qx 'address rc=255' "$d/out"; then by_address=yes; fi
echo "by name refused: $by_name; by address refused: $by_address"
[ "$by_name" = yes ] && [ "$by_address" = yes ]
