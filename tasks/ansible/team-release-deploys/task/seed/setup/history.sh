#!/bin/sh
# Last step of the seed, after the journal is cleaned: on Monday the release team published 4.1.1 and started the
# deploy its way on app-1 and app-2 (as relops), and was asked for a password on both. The seed fails when the
# answers are not the ones the ticket quotes. Grader side only: the key below never reaches /work.
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
umask 077
printf '%s' 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBWkp4Si81aE5QakhzRTU0TE00citDNXVKOWswQW1WMjN2K21DU3JIMWV3UUFBQUpETFNZR3d5MG1CCnNBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQVpKeEovNWhOUGpIc0U1NExNNHIrQzV1SjlrMEFtVjIzdittQ1NySDFld1EKQUFBRUI3RnVYeFNFejZjU1NkdzRZWnpuTThtNlZ4WlFURGx2UklIcWE4RlpKVzRCa25Fbi9tRTArTWV3VG5nc3ppdjRMbQo0bjJUUUNaWGJlLzZZSktzZlY3QkFBQUFEWEpsYkc5d2MwQnNZWEIwYjNBPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K' | base64 -d > "$d/relops"
opts="-n -T -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=20"
asked=0
for h in app-1 app-2; do
  out=$(ssh $opts -o IdentitiesOnly=yes -i "$d/relops" "relops@$h" \
    'sudo -n /usr/bin/systemctl start shop-deploy.service; echo "start rc=$?"' 2>&1 || true)
  printf '%s: %s\n' "$h" "$out"
  if printf '%s\n' "$out" | grep -q 'a password is required' && printf '%s\n' "$out" | grep -qx 'start rc=1'; then
    asked=$((asked + 1))
  fi
done
echo "release team asked for a password on $asked of 2 app hosts"
[ "$asked" = 2 ]
