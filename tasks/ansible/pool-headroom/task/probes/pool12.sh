set -u
# Sessions in the shop database per web host, by the host's address (pg_stat_activity, through the audit login,
# a member of pg_monitor); the grader's own audit sessions are not counted. Waits up to 30 s for 12 on every host.
# A failed read is retried within those 30 s: exit 3 only when no read succeeded, exit 1 with the counts of the
# last read otherwise, and exit 1 when there is no web host to count.
hosts=$(echo ${FLEET_HOSTS_web:-})
[ -n "$hosts" ] || { echo "no web host to count (FLEET_HOSTS_web is empty)"; exit 1; }
end=$(( $(date +%s) + 30 ))
reads=0; tries=0; seen=" none"; err=""
while :; do
  tries=$((tries + 1))
  if rows=$(PGCONNECT_TIMEOUT=5 PGOPTIONS='-c search_path=pg_catalog' PGPASSWORD='Audit-Mon-7731' psql -h db-1 -U audit -d shop -AtX -F ' ' -c "SELECT host(client_addr), count(*) FROM pg_stat_activity WHERE datname = 'shop' AND backend_type = 'client backend' AND usename <> 'audit' AND client_addr IS NOT NULL GROUP BY 1" 2>&1); then
    reads=$((reads + 1)); seen=""; bad=0
    for h in $hosts; do
      ip=$(getent ahostsv4 "$h" | awk 'NR == 1 { print $1 }')
      if [ -z "$ip" ]; then seen="$seen $h:unresolved"; bad=1; continue; fi
      n=$(printf '%s\n' "$rows" | awk -v ip="$ip" '$1 == ip { print $2 }')
      seen="$seen $h:${n:-0}"
      [ "${n:-0}" = 12 ] || bad=1
    done
    if [ "$bad" = 0 ]; then echo "12 sessions from every web host:$seen"; exit 0; fi
  else
    err=$(printf '%s' "$rows" | tr '\n' ' ' | cut -c1-200)
  fi
  if [ "$(date +%s)" -ge "$end" ]; then
    if [ "$reads" = 0 ]; then echo "the audit login could not read pg_stat_activity ($tries tries in 30 s): $err"; exit 3; fi
    echo "sessions per web host, 12 wanted (last of $reads reads in $tries tries):$seen"; exit 1
  fi
  sleep 1
done
