set -u
PGOPTIONS='-c search_path=pg_catalog' PGPASSWORD='Audit-Mon-7731' psql -h db-1 -U audit -d shop -AtX -F ' ' -c "SELECT nonce, id FROM public.orders WHERE nonce LIKE '${MONITOR_PREFIX}%' ORDER BY id LIMIT ${MONITOR_SENT} + 1"
