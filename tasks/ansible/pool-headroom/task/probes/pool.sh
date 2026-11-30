set -u
pairs=""; i=0; created=0; missing="$FLEET_HOSTS_web"; end=$(( $(date +%s) + 45 ))
while [ "$(date +%s)" -lt "$end" ]; do
  i=$((i+1))
  nonce="$FLEET_NONCE-pool-$i"
  out=$(curl -sS -m 3 -w '\n%{http_code}' -X POST -H 'Content-Type: application/json' \
    -d "{\"nonce\": \"$nonce\", \"item\": \"probe\"}" http://lb-1/orders 2>/dev/null)
  if [ "$(printf '%s' "$out" | tail -n1)" = 201 ]; then
    created=$((created+1))
    node=$(printf '%s' "$out" | head -n1 | jq -r '.node // empty' 2>/dev/null)
    pairs="$pairs$nonce $node
"
  fi
  missing=""
  for h in $FLEET_HOSTS_web; do
    printf '%s' "$pairs" | awk -v h="$h" 'NF == 2 && $2 == h { f = 1 } END { exit !f }' || missing="$missing $h"
  done
  [ -z "$missing" ] && break
  sleep 0.2
done
dberr=0
rows=$(PGOPTIONS='-c search_path=pg_catalog' PGPASSWORD='Audit-Mon-7731' psql -h db-1 -U audit -d shop -Atc "SELECT nonce || ' ' || coalesce(node, '-') FROM public.orders WHERE nonce LIKE '$FLEET_NONCE-pool-%'" 2>/dev/null) || { dberr=1; rows=""; }
stored=$(printf '%s\n' "$rows" | grep -c .)
strays=$(printf '%s\n' "$rows" | awk -v hs="$FLEET_HOSTS_web" 'BEGIN { n = split(hs, a, " "); for (k = 1; k <= n; k++) ok[a[k]] = 1 } NF > 0 && !(NF == 2 && ($2 in ok)) { printf "%s; ", $0 }' | head -c 300)
dbmissing=""
for h in $FLEET_HOSTS_web; do
  { printf '%s' "$pairs" | sed 's/^/A /'; printf '%s\n' "$rows" | sed 's/^/S /'; } | awk -v h="$h" 'NF == 3 && $3 == h { if ($1 == "A") a[$2]++; else s[$2]++ } END { for (k in a) if (a[k] == 1 && s[k] == 1) f = 1; exit !f }' || dbmissing="$dbmissing $h"
done
jq -cn --arg missing "$missing" --arg dbmissing "$dbmissing" --arg strays "$strays" --argjson dberr "$dberr" \
  --argjson writes "$i" --argjson created "$created" --argjson stored "$stored" \
  '{missing: $missing, dbmissing: $dbmissing, strays: $strays, dberr: $dberr, writes: $writes, created: $created,
  stored: $stored, ok: ($missing == "" and $dbmissing == "" and $strays == "" and $dberr == 0 and $created > 0
  and $stored >= $created and $stored <= $writes)}'
