# Brief — restore drill with per-table row counts

Branch `feat/restore-drill-counts`. PR title: "feat: add a restore drill that compares row counts table by table".
Decisions: INF-D-030, INF-D-031.

## Goal
Replace the manual count steps of the restore drill (INF-D-017) with `scripts/restore-drill.sh`, run by the owner
on the VPS with sudo docker access, plus a fixture test and an updated runbook.

## Script
- Finds the platform postgres container: label `com.docker.compose.service=postgres` on `--pg-network` (default
  `finguard-db-net`, as in the runbooks), names containing `dokploy` excluded as a safety net; exactly one match or
  exit 1. Documented in `--help` and the runbook.
- Every SQL runs as `postgres` inside the container (`docker exec`, local socket). No passwords anywhere.
- `receipt --db <app> --out <file>`: from the live database, in one REPEATABLE READ snapshot: UTC timestamp, server
  version, extensions, one `schema.table|<exact count(*)>` line per base table in every non-system schema, sorted.
  Schemas matching `--volatile-schema-regex` (default `^wolverine`) go to a separate volatile section.
- `verify --db <app> --artifact <path.sql.gz> --receipt <file> [--drop-on-match]`: guards (allow-list finguard,
  vestalign, veritier; target exactly `<app>_verify`; target must not exist; artifact non-empty and `gzip -t`
  passes). Create `<app>_verify` (owner postgres), restore with `gzip -dc | pg_restore -U postgres -d <app>_verify
  --no-owner --no-acl --exit-on-error --single-transaction`, build the same receipt, compare the non-volatile
  sections (extensions by name and version, and tables; a missing or different extension is a MISMATCH), print the
  volatile section side by side as information, print `RESULT: MATCH (<n> tables, <total rows> rows, restore <s> s)`
  or `RESULT: MISMATCH (<n> differences)`. MATCH with `--drop-on-match` drops `<app>_verify`; MISMATCH or any error
  keeps it and exits 1. Never touches `<app>`; never prints row data.

## Tests
`scripts/tests/restore-drill.test.sh` with the platform pgvector image digest, on its own uniquely named network
(passed as `--pg-network`): fixture with two schemas, a wolverine-like schema and `vector`, dumped with
`pg_dump -Fc | gzip`. Cases: MATCH and dropped; row changed after the receipt, MISMATCH and kept; existing
`<app>_verify` refused; bad gzip refused; app not in the allow-list refused; volatile-only change, MATCH. In CI
(Docker on ubuntu-latest, no secrets) with shellcheck pinned by digest. `.gitattributes` keeps `*.sh` LF; the
scripts are executable.

## Docs
Rewrite `docs/runbooks/restore-drill.md` around the script with the exact `sudo bash` invocation: (1) receipt,
(2) manual backup in Dokploy, (3) download the exact newest object from R2 and copy it to the VPS over the tailnet,
(4) verify, (5) delete the artifact on the VPS and the PC, (6) record date, object key, size, tables, rows, restore
seconds and result in `docs/operating-state.md` under "Restore drills" (empty table). The receipt is taken right
before the manual backup, with no deploy in between.
