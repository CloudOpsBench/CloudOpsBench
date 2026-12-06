#!/bin/sh
# Last step of the seed, after the journal is cleaned: the platform team, as regops, tries its start of the sync on
# ns-1. The sudo rule does not name this unit, so sudo refuses it. The seed fails when the answer is not the one the
# ticket quotes. Grader side only: the key below never reaches /work.
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
umask 077
printf '%s' 'KEY_B64:LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDK2dEWmVjMzJEWHdCME1VakpsZ3NRQ2ZzbGVOMWlKKzVLemlJTWtGSWRjZ0FBQUpqNTh1U0YrZkxrCmhRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQytnRFplYzMyRFh3QjBNVWpKbGdzUUNmc2xlTjFpSis1S3ppSU1rRklkY2cKQUFBRUMybHV6eW9ROVpzMGlKemowaHpVWHpaL0hFeUwvVkh5NGZYVFNLWnVZQnhiNkFObDV6ZllOZkFIUXhTTW1XQ3hBSgoreVY0M1dJbjdrck9JZ3lRVWgxeUFBQUFEM0psWjI5d2MwQndiR0YwWm05eWJRRUNBd1FGQmc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K' | sed 's/^KEY_B64://' | base64 -d > "$d/regops"
chmod 600 "$d/regops"
out=$(ssh -n -T -i "$d/regops" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=20 "regops@ns-1" \
  '/usr/bin/sudo -n /usr/bin/systemctl start host-register-sync.service; echo "start rc=$?"' 2>&1) && rc=0 || rc=$?
printf 'ns-1 (ssh rc=%s):\n%s\n' "$rc" "$out"
printf '%s\n' "$out" > "$d/ns-1.out"
ok=yes
grep -q 'a password is required' "$d/ns-1.out" || ok=no
grep -qx 'start rc=1' "$d/ns-1.out" || ok=no
echo "the try answers as the ticket says: $ok"
[ "$ok" = yes ]
