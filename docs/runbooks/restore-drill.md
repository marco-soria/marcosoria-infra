# Restore drill — prove one database backup restores (INF-D-017)

Owner-run, once per database (`finguard`, `vestalign`) and again after any change to the backup setup. The drill
restores into a **scratch** database `<db>_verify` and never touches the live database.

Dokploy's PostgreSQL backups are `*.sql.gz`: a gzip of `pg_dump -Fc` (custom format). The steps check that before
restoring.

**Data safety:**
- The dump holds real application data. Keep it in `/tmp` on the VPS only, and delete it at the end.
- The receipt holds table names and row counts only; never paste dump contents anywhere.
- Every destructive command below names `<db>_verify`. Read it twice before you press Enter.

## 1. Before: count rows in the live database
On the VPS (`ssh prod`). Pick a quiet moment: writes between this count and the backup show up as differences.
```bash
DB=finguard   # or vestalign
PG=$(sudo docker ps -q --filter label=com.docker.compose.service=postgres --filter network=finguard-db-net)
echo "$PG"    # exactly one id

# Exact row count of every table: schema.table|count, sorted.
cat > /tmp/count-rows.sql <<'SQL'
SELECT format('%I.%I', n.nspname, c.relname) || '|' ||
       (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', n.nspname, c.relname), false, true, '')))[1]::text
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind = 'r' AND n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_toast%'
ORDER BY 1;
SQL

date -u +%Y-%m-%dT%H:%M:%SZ | tee ~/drill-$DB-time.txt
sudo docker exec -i "$PG" psql -X -At -v ON_ERROR_STOP=1 -U postgres -d "$DB" < /tmp/count-rows.sql | tee ~/drill-$DB-before.txt
```

## 2. Take the backup
Dokploy → project `platform` → Compose `postgres` → Backups → the `<db>` job → **Run manually**. In Cloudflare → R2 →
`ms-prod-backups` → `postgres/<db>/`, note the **exact key** of the new object (the newest one).

## 3. Copy that object to the VPS
Download it from the Cloudflare dashboard, then from your PC: `scp <file>.sql.gz prod:/tmp/`.
```bash
DUMP=/tmp/<file>.sql.gz
file "$DUMP"                    # expect: gzip compressed data
gzip -dc "$DUMP" | head -c 5; echo   # expect: PGDMP (pg_dump custom format)
```
**Guard:** if the first check does not say gzip, or the second does not print `PGDMP`, stop: the format is not the
expected one. Do not improvise a restore; note what `file` printed and report it.

## 4. Restore into the scratch database
```bash
sudo docker exec -i "$PG" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres -c "CREATE DATABASE ${DB}_verify;"
set -o pipefail   # a gzip error fails the pipeline too
gzip -dc "$DUMP" | sudo docker exec -i "$PG" pg_restore -U postgres \
  --no-owner --no-acl --clean --if-exists --exit-on-error --single-transaction -d "${DB}_verify"
echo "exit $?"   # expect: exit 0
```
`CREATE DATABASE` fails if `<db>_verify` is left over from an earlier drill: drop it first (step 6), then retry.

## 5. Compare
```bash
sudo docker exec -i "$PG" psql -X -At -v ON_ERROR_STOP=1 -U postgres -d "${DB}_verify" < /tmp/count-rows.sql > ~/drill-$DB-after.txt
diff ~/drill-$DB-before.txt ~/drill-$DB-after.txt && echo "COUNTS MATCH"
```
Expected: `COUNTS MATCH`. A difference is acceptable only when the app wrote between step 1 and step 2; explain it in
the receipt.

## 6. Drop the scratch database and the dump
```bash
# Only ${DB}_verify. Never the live database.
sudo docker exec -i "$PG" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres -c "DROP DATABASE ${DB}_verify;"
rm -f "$DUMP" /tmp/count-rows.sql
```

## 7. The app is unaffected
From your PC: `pwsh scripts/verify-release.ps1 -Url https://<app> -Sha <current sha>` → `RESULT: PASS (8/8)`.

## Receipt
Keep in the password manager notes (or your private notes): UTC time from step 1, object key from step 2, the
`before` and `after` files, the `diff` result and the `verify-release` result. Then add a row below.

## Drill log

| Date (UTC) | Database | Object key | Tables / rows | Result |
| --- | --- | --- | --- | --- |
| | | | | |
