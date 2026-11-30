set -u
got=$(PGOPTIONS='-c search_path=pg_catalog' PGPASSWORD='Audit-Mon-7731' psql -h db-1 -U audit -d shop -Atc "SELECT count(*) || ' ' || md5(string_agg(id || '|' || nonce || '|' || item || '|' || coalesce(node, '') || '|' || extract(epoch FROM created_at)::bigint, ',' ORDER BY nonce)) FROM public.orders WHERE nonce LIKE 'seed-%'") || exit 3
echo "$got"
[ "$got" = "40 322b0c1caa1f5dcb566935da9e9fba40" ]
