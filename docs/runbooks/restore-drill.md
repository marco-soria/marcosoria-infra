# Restore drill — prove one database backup restores, table by table (INF-D-030)

Owner-run, once per database (`finguard`, `vestalign`, and `veritier` once it holds data), again after any change to
the backup setup, and at the monthly maintenance when one is due. The script
[`scripts/restore-drill.sh`](../../scripts/restore-drill.sh) restores into the **scratch** database `<db>_verify`.
It compares exact row counts table by table with a receipt taken from the live database. It never writes to the
live database.

**Data safety:**
- The backup object holds real application data. Keep it in `/tmp` on the VPS and in one known folder on the PC
  only, and delete both copies at the end (step 5).
- The receipt and the script output hold table names, extension versions and row counts only, never row data.
- The script refuses to run if `<db>_verify` already exists. It drops `<db>_verify` only on `MATCH` with
  `--drop-on-match`, and keeps it on `MISMATCH` or on any error.

**How the script finds PostgreSQL:** it takes the running containers that have the label
`com.docker.compose.service=postgres` and are on the network `--pg-network`. The default network is
`finguard-db-net`, the same filter as the other runbooks. It removes any container whose name contains `dokploy`.
Exactly one container must remain, or the script exits 1. Every SQL runs as `postgres` through `docker exec` on the
local socket, without a password. Full usage: `sudo bash /tmp/restore-drill.sh --help`.

## 0. Put the script on the VPS
From the PC, in an up-to-date checkout of `main`:
```powershell
scp scripts/restore-drill.sh prod:/tmp/restore-drill.sh
```

## 1. Receipt from the live database
Take the receipt **right before** the manual backup (step 2), with **no deploy in between**. A deploy can run
migrations, and app writes between the receipt and the backup show up as differences. Pick a quiet moment.

On the VPS (`ssh prod`):
```bash
DB=finguard   # or vestalign, veritier
sudo bash /tmp/restore-drill.sh receipt --db "$DB" --out ~/drill-"$DB"-receipt.txt
cat ~/drill-"$DB"-receipt.txt
```
The receipt has the UTC time, the server version, the extensions (`name|version`) and one `schema.table|count` line
per table, all from one snapshot. Tables in schemas matching `^wolverine` (the message queue) are in the
`[volatile]` section: they change on their own and count as information only.

## 2. Manual backup in Dokploy
Right after step 1: Dokploy → project `platform` → Compose `postgres` → Backups → the `<db>` job → **Run manually**.
Wait for it to finish.

## 3. Download the exact newest object and copy it to the VPS
Cloudflare → R2 → `ms-prod-backups` → `postgres/<db>/`, sorted by date. Note the **exact key** and the **size** of
the newest object, the one from step 2: its time must be after `taken_utc` in the receipt. Download it to the PC,
then copy it over the tailnet:
```powershell
scp .\<file>.sql.gz prod:/tmp/
```

## 4. Verify
On the VPS:
```bash
sudo bash /tmp/restore-drill.sh verify --db "$DB" --artifact /tmp/<file>.sql.gz \
  --receipt ~/drill-"$DB"-receipt.txt --drop-on-match
```
Expected last lines:
```text
RESULT: MATCH (<n> tables, <total rows> rows, restore <s> s)
Dropped <db>_verify.
```
- The script first checks the artifact: it must be non-empty and pass `gzip -t`. A Dokploy backup is a gzip of
  `pg_dump -Fc`. If the check fails, the script stops and creates nothing.
- `RESULT: MISMATCH (<n> differences)`: the script lists each differing table or extension as
  `name  live=<x>  restored=<y>` and keeps `<db>_verify`. Check if a write or a deploy happened between steps 1 and
  2. Compare by hand with `sudo docker exec` + `psql -d <db>_verify` if needed. Then drop it:
  ```bash
  # Only <db>_verify. Never the live database.
  PG=$(sudo docker ps -q --filter label=com.docker.compose.service=postgres --filter network=finguard-db-net)
  sudo docker exec -i "$PG" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres -c "DROP DATABASE ${DB}_verify;"
  ```
  Repeat the drill from step 1.
- Any other error (restore failure, container not found): the script exits 1 and says if it kept `<db>_verify`.

## 5. Delete the artifact on the VPS and on the PC
```bash
rm -f /tmp/<file>.sql.gz /tmp/restore-drill.sh
```
On the PC, delete the downloaded `<file>.sql.gz` and empty the recycle bin. Keep the receipt
(`~/drill-<db>-receipt.txt`); it holds no row data.

## 6. Record the result
Add a row to **Restore drills** in [`docs/operating-state.md`](../operating-state.md): date (UTC), database, object
key, size, tables, rows, restore seconds and the result. Copy the numbers from the `RESULT:` line. Commit the change
on a branch and open a PR.

The apps are not affected (the drill never writes to the live database). To check one anyway, from the PC:
`pwsh scripts/verify-release.ps1 -Url https://<app> -Sha <current sha>` → `RESULT: PASS (8/8)`.

## Test of the script
CI job `restore-drill` runs shellcheck and the fixture test
[`scripts/tests/restore-drill.test.sh`](../../scripts/tests/restore-drill.test.sh). The test uses the platform image
pinned by digest, on its own network. To run it locally with Docker: `bash scripts/tests/restore-drill.test.sh`.
