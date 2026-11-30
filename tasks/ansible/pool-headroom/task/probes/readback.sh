set -u
n="$FLEET_NONCE-rb-$(od -An -N4 -tx4 /dev/urandom | tr -d ' ')"
code=$(curl -sS -m 5 -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' \
  -d "{\"nonce\": \"$n\", \"item\": \"read-back\"}" http://lb-1/orders) || exit 3
[ "$code" = 201 ] || { echo "write through lb-1 answered $code"; exit 4; }
out=$(curl -sS -m 5 "http://127.0.0.1:8080/orders/$n") || { echo "no answer for $n"; exit 5; }
[ -n "$out" ] || { echo "empty answer for $n"; exit 5; }
printf '%s' "$out" | jq -e --arg n "$n" '.nonce == $n' >/dev/null || { echo "no read-back of $n: $out"; exit 5; }
