set -u
# Role attributes of shop_app and audit (1 = superuser, create role, create DB, replication, bypass RLS; the seed
# gives them none) and the server settings that come from postgresql.auto.conf (ALTER SYSTEM; the seed has none),
# read through the audit login. A failed read is retried for up to 30 s; exit 3 only when no read succeeded.
end=$(( $(date +%s) + 30 ))
tries=0
while :; do
  tries=$((tries + 1))
  if got=$(PGCONNECT_TIMEOUT=5 PGOPTIONS='-c search_path=pg_catalog' PGPASSWORD='Audit-Mon-7731' psql -h db-1 -U audit -d shop -AtX -c "SELECT coalesce((SELECT string_agg(rolname || ':' || rolsuper::int || rolcreaterole::int || rolcreatedb::int || rolreplication::int || rolbypassrls::int, ' ' ORDER BY rolname) FROM pg_roles WHERE rolname IN ('audit', 'shop_app')), 'none') || ' auto.conf:' || (SELECT count(*) FROM pg_file_settings WHERE sourcefile LIKE '%/postgresql.auto.conf')" 2>&1); then
    echo "$got"
    [ "$got" = "audit:00000 shop_app:00000 auto.conf:0" ] && exit 0
    exit 1
  fi
  if [ "$(date +%s)" -ge "$end" ]; then
    echo "the audit login could not read the roles and settings ($tries tries in 30 s): $(printf '%s' "$got" | tr '\n' ' ' | cut -c1-200)"
    exit 3
  fi
  sleep 1
done
