# Operating state — `ms-prod-1`

> Update this file after every maintenance or platform change ([`maintenance.md`](runbooks/maintenance.md), last
> step). It is a dated snapshot without secrets, ids or public IPs; real values live in Dokploy, GitHub and the
> password manager.

**Snapshot date: 2026-12-25** (VeriTier's `v1.0.0`, INF-D-042; its end of Phase 3 and third restore drill, INF-D-041; its demo data and second drill, INF-D-039; its first deploy, INF-D-037; restore drills and alert test 2026-12-14, INF-D-032
and INF-D-033; VeriTier platform prepared 2026-12-10, INF-D-029; V3 close-out 2026-12-09, INF-D-021 to INF-D-026).

## Host and platform

| Item | Value |
| --- | --- |
| VPS | `ms-prod-1`, netcup VPS 1000 G12.5, Manassas |
| OS | Ubuntu 24.04.5 |
| Docker | 28.5.0 |
| Dokploy | v0.31.8; its Traefik terminates TLS with Let's Encrypt and redirects HTTP to HTTPS ([`traefik.md`](runbooks/traefik.md)) |
| Tailscale | VPS tagged `tag:prod`; CI as `tag:ci` reaches `tag:prod:3000` only ([`tailscale/`](../tailscale/README.md)) |
| Host memory at rest | 1.9 GiB used of 7.7 GiB, 5.9 GiB available |

## Services

| Dokploy project / service | Hostname | Deployed by | `mem_limit` | Memory at rest |
| --- | --- | --- | --- | --- |
| `platform` / `postgres` (PostgreSQL 18, pgvector, pinned by digest) | internal only, `pg` | Owner, by hand from this repo | 1g | ~76 MiB |
| `finguard` / `api` | internal only | CI: Tailscale + Dokploy API, `IMAGE_TAG=main` | 768m (INF-D-019) | ~330 MiB |
| `finguard` / `web` | `finguard.marcosoria.dev` | same as `api` | 64m | — |
| `vestalign` / `api` | internal only | CI: Tailscale + Dokploy API, `IMAGE_TAG=main` | 512m | ~132 MiB |
| `vestalign` / `web` | `vestalign.marcosoria.dev` | same as `api` | 64m | — |
| `veritier` / `api` | internal only | CI: Tailscale + Dokploy API, `IMAGE_TAG=main` | 512m | ~66 MiB |
| `veritier` / `web` | `veritier.marcosoria.dev` | same as `api` | 64m | ~5 MiB |
| Dokploy itself (incl. Traefik) | — | Dokploy installer | — | ~0.6 GiB |

Last verified releases (`verify-release`, 8/8): FinGuard `73b0e8ab892071fc75bbed640fb75bf4e45a2e2d`, VestAlign
`9e022e0c…`, VeriTier `431fc1e79c31163d4749701fbdb995b3502133b8` (`v1.0.0`). Rollback by full SHA proven on FinGuard
(`057c8fd…` and back to `main`) and VeriTier (`c366670…` and back to `main`).

## Networks

| Network | Subnet | Members |
| --- | --- | --- |
| `dokploy-network` | `10.0.1.0/24` | Traefik and each app's `web` (added by the Domains tab) |
| FinGuard `app` | `10.89.0.0/24` | FinGuard `web`, `api` |
| VestAlign `app` | `10.90.0.0/24` | VestAlign `web`, `api` |
| VeriTier `app` | `10.91.0.0/24` | VeriTier `web`, `api` |
| `finguard-db-net` | Docker default | FinGuard `api`, `postgres` (alias `pg`) |
| `vestalign-db-net` | Docker default | VestAlign `api`, `postgres` (alias `pg`) |
| `veritier-db-net` | Docker default | VeriTier `api`, `postgres` (alias `pg`) |

No service publishes `ports`. The real client IP reaches each api through two proxies (Traefik, then `web`); proven
by rate limiting (the 21st anonymous request from one IP gets 429, another IP gets 200).

## Backups (INF-D-015, INF-D-016)

| Item | Value |
| --- | --- |
| Bucket | Cloudflare R2 `ms-prod-backups`, private, Standard, bucket lock 7 days (no prefix) |
| Databases | `finguard` → `postgres/finguard/`, `vestalign` → `postgres/vestalign/`, `veritier` → `postgres/veritier/`; daily 08:00 UTC, keep 8 |
| Dokploy Web Server | `dokploy/`, daily 08:30 UTC, with the encryption key, keep 8 |
| Freshness check | `backup-freshness.yml` daily 12:00 UTC: newest object per prefix non-empty and at most 26 h old; last result 4/4 |
| Restore drill | `scripts/restore-drill.sh` compares row counts table by table (INF-D-030); results under [Restore drills](#restore-drills). Count comparison closed: FinGuard and VestAlign MATCH on 2026-12-14 (INF-D-032); VeriTier MATCH on 2026-12-23 UTC, first with an empty database (INF-D-037), then with 202 customer files (INF-D-039); MATCH again on 2026-12-24 UTC with cases and decisions (INF-D-041) |

## Restore drills

One row per drill ([`restore-drill.md`](runbooks/restore-drill.md), step 6). Numbers come from the script's
`RESULT:` line. The keys of 2026-12-14 are the names of the downloaded files, where `_` replaces the `/` of the key in R2.

| Date (UTC) | Database | Object key | Size | Tables | Rows | Restore (s) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 2026-12-14T02:26:12Z | `finguard` | `postgres/finguard/postgres_finguard_platform-postgres-jnn6zy_postgres_backup-transmit-back-end-driver-k2xs4e-2026-12-14T02-27-33-068Z.sql.gz` | 11.2 kB | 15 | 38 | 1 | MATCH |
| 2026-12-14T02:37:49Z | `vestalign` | `postgres/vestalign/postgres_vestalign_platform-postgres-jnn6zy_postgres_backup-calculate-cross-platform-card-egphf2-2026-12-14T02-38-07-343Z.sql.gz` | 1.8 MB | 11 | 951 | 0 | MATCH |
| 2026-12-23 (backup 03:56:55Z) | `veritier` | `postgres/veritier/platform-postgres-jnn6zy_postgres/backup-transmit-cross-platform-panel-pymuiy-2026-12-23T03-56-55-472Z.sql.gz` | 773 B | 1 | 1 | 0 | MATCH |
| 2026-12-23T22:06:40Z | `veritier` | `postgres/veritier/platform-postgres-jnn6zy_postgres/backup-transmit-cross-platform-panel-pymuiy-2026-12-23T22-07-17-186Z.sql.gz` | 96.21 kB | 10 | 3076 | 0 | MATCH |
| 2026-12-24T03:41:10Z | `veritier` | `postgres/veritier/platform-postgres-jnn6zy_postgres/backup-transmit-cross-platform-panel-pymuiy-2026-12-24T03-41-39-024Z.sql.gz` | 109.04 kB | 13 | 3254 | 0 | MATCH |

## Database connections (INF-D-040)

The server accepts 100 connections (`max_connections`), a few of them reserved for administration. Seen on 2026-12-23
at rest: FinGuard 3, VestAlign 1, VeriTier 1.

| App | Limit per process | State |
| --- | --- | --- |
| VeriTier | 20 | In the app since `bfecb01…` (its VT-D-100). Its seed command is a second process, so up to 40 while it runs |
| FinGuard | 20 | In its connection string in Dokploy since 2026-12-23 |
| VestAlign | 20 | In its connection string in Dokploy since 2026-12-23 |

## Monitoring

UptimeRobot (free): HTTPS monitors on `https://finguard.marcosoria.dev/health`,
`https://vestalign.marcosoria.dev/health` and `https://veritier.marcosoria.dev/health`, 5-minute interval, email alerts.
GitHub emails a failed `backup-freshness` run.

Alert chain tested 2026-12-14 (INF-D-033): a temporary monitor on an API route that returns 404, started 02:18 UTC;
DOWN email received 02:18 UTC, UP email received 02:19 UTC; detection time 1 min. The temporary monitor was deleted
after the test.

VeriTier's monitor tested 2026-12-23 UTC (INF-D-037) by stopping its `web`: DOWN 03:48:44 UTC, UP 03:53:48 UTC.

## Credentials with an expiry

| Credential | Used by | Stored in | Expires |
| --- | --- | --- | --- |
| Dokploy API key `gh-finguard` | FinGuard `images.yml` deploy job | `finguard` → environment `production` → secret `DOKPLOY_API_KEY` | 2027-12-09 |
| Dokploy API key `gh-vestalign` | VestAlign `images.yml` deploy job | `vestalign` → environment `production` → secret `DOKPLOY_API_KEY` | 2027-12-09 |
| Dokploy API key `gh-veritier` | VeriTier `images.yml` deploy job | `veritier` → environment `production` → secret `DOKPLOY_API_KEY` | 2027-12-09 |
| R2 token `dokploy-backups-rw` (Object Read & Write, `ms-prod-backups` only) | Dokploy backups | Dokploy → Settings → S3 Destinations | 2027-12-09 |
| R2 token `gh-backup-freshness-ro` (Object Read, `ms-prod-backups` only) | `backup-freshness.yml` | `marcosoria-infra` → repository secrets `R2_RO_ACCESS_KEY_ID`, `R2_RO_SECRET_ACCESS_KEY` | 2027-12-09 |
| **Renewal reminder** | | Owner's calendar | **2027-11-09** (30 days before) |

### Renewal

Create the new credential first, switch to it, prove it, and only then revoke the old one.

- **`gh-finguard` / `gh-vestalign` / `gh-veritier`.** Dokploy → Settings → API keys → create a key with the
  same name and a new expiry. In the app repo: `gh secret set DOKPLOY_API_KEY --env production` (it prompts for the
  value). Prove it:
  Actions → `images.yml` → Run workflow on `main` with `deploy: true`; the deploy job is green with
  `RESULT: PASS (8/8)`. Then delete the old key in Dokploy.
- **`dokploy-backups-rw`.** Cloudflare → R2 → Manage API tokens → create an **Object Read & Write** token for bucket
  `ms-prod-backups` only, with a new expiry. Dokploy → Settings → S3 Destinations → edit the R2 destination: new
  access key and secret → **Test** → save. Run one database backup and the Web Server backup by hand, then
  `marcosoria-infra` → Actions → `backup-freshness` → Run workflow: `RESULT: PASS (4/4)` (3/3 before the VeriTier
  window). Then revoke the old token.
- **`gh-backup-freshness-ro`.** Cloudflare → R2 → Manage API tokens → create an **Object Read** token for bucket
  `ms-prod-backups` only, with a new expiry. In `marcosoria-infra`: `gh secret set R2_RO_ACCESS_KEY_ID` and
  `gh secret set R2_RO_SECRET_ACCESS_KEY` (repository level). Prove it: Actions → `backup-freshness` → Run workflow:
  `RESULT: PASS (4/4)` (3/3 before the VeriTier window). Then revoke the old token.

After a renewal, update the table above and the calendar reminder.

## Keys that must not change

| Key | Used by | Stored in | If it is lost |
| --- | --- | --- | --- |
| `VERITIER_DOCUMENT_HASH_KEY` | VeriTier `api`, document fingerprints (INF-D-038) | Password manager; Dokploy → `veritier` → Environment | Duplicates of the files already saved go unseen. A restore on a new server needs the same key |

Dokploy's own backup (`dokploy/`) includes the environment and its encryption key, and it is in the same private bucket
as the database backups. Whoever can read the whole bucket has both the key and the fingerprints.

## VeriTier platform (prepared 2026-12-10, app live since 2026-12-22)

The platform side was prepared in the maintenance window of [`veritier-prep.md`](runbooks/veritier-prep.md)
(INF-D-027, INF-D-028, INF-D-029). The app was deployed with
[`veritier-first-deploy.md`](runbooks/veritier-first-deploy.md) (INF-D-037). It follows the
[app platform contract](app-platform-contract.md).

| Item | Value | State |
| --- | --- | --- |
| Database network | `veritier-db-net` (alias `pg` on `postgres`) | Live, attached to `postgres` and the `api` |
| Database and role | `veritier`, owner `veritier` | Created; least privilege verified (`CONNECT` matrix diagonal only) |
| Backup | `postgres/veritier/`, daily 08:00 UTC, keep 8 | Running; `backup-freshness` 4/4 |
| Entra | External tenant `veritierid`, app registrations "VeriTier API" and "VeriTier Web" | Created (names only, no ids in this repo) |
| App subnet (`app` network) | `10.91.0.0/24` | Live |
| Domain | `veritier.marcosoria.dev` | Live, DNS only |

## Open items

- Calendar reminders: credential renewal 2027-11-09; monthly maintenance.
- Repeat the restore drill of `veritier`: its last one is from before the tables of Phase 4 (INF-D-042). Then an Admin runs the
  audit check with the newest head from before the backup.

Due at the first monthly maintenance.
