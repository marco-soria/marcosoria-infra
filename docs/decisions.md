# Decisions — marcosoria-infra

Append-only (CI-enforced): to change a decision, add a new entry that supersedes it. App-side decisions keep their
own IDs (FinGuard `D-NNN`, VestAlign `VA-*`); this log uses `INF-D-NNN`.

## V2 — shared platform and first deploy (2026-12-09, brief `brief-v2-shared-platform-first-deploy.md`)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-001 | This public repository holds the platform and the VPS Compose files of both apps; Dokploy reads it over Git from `main`, auto-deploy off. No secrets, IPs or ids are committed | D-498 |
| INF-D-002 | Layout: `platform/postgres/`, `apps/<app>/`, `scripts/`, `tests/`, `docs/runbooks/`, `docs/decisions.md` | |
| INF-D-003 | Shared PostgreSQL is a Dokploy Compose service from `pgvector/pgvector:pg18-trixie` pinned by digest; named volume, no `ports`, `mem_limit: 1g`, `shared_buffers=256MB`, healthcheck `pg_isready`. It declares the networks `finguard-db-net` and `vestalign-db-net` (fixed names) with the alias `pg` on both | D-499. A Dokploy "Database" service was rejected: one custom image on two isolated networks is simpler in Compose |
| INF-D-004 | `bootstrap.sql` is run once by the owner with `psql` as superuser inside the container; passwords are psql variables, never in the file. It is idempotent and rerun only with the same passwords (`ALTER ROLE` resets them) | VA-AR-003: `vector` is created in `vestalign` only |
| INF-D-005 | App Compose files are derived from each app's generated compose: images `${API_IMAGE_REPO}:${IMAGE_TAG}` / `${WEB_IMAGE_REPO}:${IMAGE_TAG}`, `pull_policy: always`, `expose` only, `mem_limit` api 512m / web 64m, every value `${VAR:?}`. `web` does not declare `dokploy-network`: the Domains tab adds it | D-500, D-501 |
| INF-D-006 | Connection strings use host `pg` and `Timeout=5`; they are one environment value per app, built by the owner in Dokploy | VA-R-010 |
| INF-D-007 | `scripts/check-drift.ps1` fails when the `environment` keys of `api`/`web` differ from the apps' generated compose on `main`; it runs in CI on PRs, on `main` and weekly | |
| INF-D-008 | `scripts/verify-release.ps1` is the read-only release check (redirect, certificate, both version endpoints, health, a 401, CSP) and prints a UTC receipt | |
| INF-D-009 | GitHub Actions are pinned by full SHA and updated weekly by Dependabot in one grouped PR | |

## V3 — CI deploys, backups, restore drill and monitoring (2026-12-09, brief `brief-v3-ci-deploy-backups-monitoring.md`)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-010 | Each app's `images.yml` deploys after the image push, only on `workflow_run` from `main` (manual dispatch only with input `deploy: true`), environment `production`, `if: vars.DEPLOY_ENABLED == 'true'`, concurrency `ms-prod-<app>` without cancel-in-progress. It skips when the commit is no longer the head of `main` | D-504. A separate deploy repository or workflow was rejected |
| INF-D-011 | CI reaches the VPS through Tailscale only: `tailscale/github-action`, OAuth client, ephemeral nodes tagged `tag:ci`. The VPS is tagged `tag:prod`; policy `tailscale/policy.hujson` (pasted by the owner): members → `tag:prod:*`, `tag:ci` → `tag:prod:3000` only, tests deny `tag:prod:22` and `tag:prod:5432`. CI calls the MagicDNS name `ms-prod-1:3000` | D-504. A public Dokploy webhook was rejected. Tag instead of a `hosts` entry so no IP is committed |
| INF-D-012 | CI deploys with `POST http://ms-prod-1:3000/api/compose.deploy` and the app's `composeId`, with one Dokploy API key per app repo (with expiry). Per repo, in environment `production`: secrets `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`, `DOKPLOY_API_KEY`; variables `DEPLOY_ENABLED`, `DOKPLOY_HOST`, `DOKPLOY_COMPOSE_ID`, `APP_URL` | A shared key across repos was rejected |
| INF-D-013 | Dokploy runs the moving tag `IMAGE_TAG=main` (`pull_policy: always`). Rollback and pinning by full SHA: set `IMAGE_TAG` to an earlier full SHA in Dokploy, deploy, then back to `main`. Supersedes the "immutable full-SHA tag" part of INF-D-005 and the AGENTS.md image rule for app images; platform images stay pinned by digest | D-505, supersedes D-501 for normal deploys. CI editing Dokploy env vars was rejected |
| INF-D-014 | `verify-release.ps1 -WaitSeconds N` polls both version endpoints and `/health` every 10 s until they serve the SHA and `/health` is 200, or N seconds pass, then runs the eight checks; the receipt gets a `wait:` line. The deploy jobs check out this repository at a pinned commit and run it with `-WaitSeconds 300` | Trusting "API accepted" was rejected |
| INF-D-015 | Backups go to Cloudflare R2 bucket `ms-prod-backups` (private, Standard, bucket lock 7 days, keep 8 daily), written by a bucket-scoped Object Read & Write token with expiry. Dokploy backs up databases `finguard` and `vestalign` daily at 08:00 UTC (prefixes `postgres/finguard/`, `postgres/vestalign/`) and the Web Server daily at 08:30 UTC to `dokploy/` with the encryption key | D-506. Volume snapshots only were rejected |
| INF-D-016 | `backup-freshness.yml` (daily 12:00 UTC + manual) runs `scripts/backup-freshness.ps1` with a read-only R2 token (secrets `R2_RO_ACCESS_KEY_ID`, `R2_RO_SECRET_ACCESS_KEY`, variable `R2_ENDPOINT`): it fails when the newest object under any prefix is older than 26 h, empty or missing. It runs only when the variable `BACKUP_FRESHNESS_ENABLED` is `true` (set at the end of B6); once enabled, missing secrets fail it | D-506. Trusting the schedule was rejected |
| INF-D-017 | One restore drill per database into `<db>_verify` (never the live database): row counts before the backup, `gzip -dc \| pg_restore --no-owner --no-acl --clean --if-exists --exit-on-error --single-transaction`, compare, drop the scratch database; logged in `docs/runbooks/restore-drill.md` | D-506. Dokploy dumps are gzip of `pg_dump -Fc`, checked before restoring |
| INF-D-018 | External monitoring with UptimeRobot (free): HTTPS monitors on `/health` of both apps, 5 minutes, email alerts; monthly maintenance checklist in `docs/runbooks/maintenance.md` | D-507. A self-hosted monitor on the same VPS was rejected |
| INF-D-019 | FinGuard `api` `mem_limit` is 768m (330 MiB of 512 at rest on the VPS). Supersedes the api limit of INF-D-005 for FinGuard; VestAlign api stays 512m | D-508. Watched in the monthly maintenance |
| INF-D-020 | The HTTP→HTTPS redirect on Traefik's `web` entrypoint in Dokploy's `traefik.yml` is documented verbatim in `docs/runbooks/traefik.md`; the Web Server backup covers the file | D-503 |

## V3 close-out — platform in operation (2026-12-09, brief `brief-32-phase-6-close-out.md`)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-021 | V3 closed: CI deploys through Tailscale and the Dokploy API verified 8/8 by `verify-release` for both apps (FinGuard `73b0e8ab892071fc75bbed640fb75bf4e45a2e2d`, VestAlign `9e022e0c…`); rollback by full SHA proven on FinGuard (`057c8fd…` and back to `main`) | D-510. Owner report 2026-12-09 |
| INF-D-022 | Backups running: daily per database and the Dokploy Web Server with its encryption key to R2 `ms-prod-backups` (7-day lock); `backup-freshness` 3/3; VestAlign restore into `vestalign_verify` proven (tables present) | D-511 |
| INF-D-023 | UptimeRobot monitors on `/health` for both apps (5 minutes, email alerts) are live | D-512 |
| INF-D-024 | Phase 6 closed; FinGuard release `v2.0.0-vps` marks the VPS version; FinGuard enters maintenance mode with the monthly checklist in this repository | D-513 |
| INF-D-025 | R-74 closed: a 9.0 MB upload went through Traefik in 1.96 s | FinGuard R-74 |
| INF-D-026 | Platform in operation; maintenance monthly per `docs/runbooks/maintenance.md`. `docs/operating-state.md` is the dated snapshot of the platform (versions, limits, networks, backups, monitors, credential expiry, open items) and is updated after every maintenance or platform change | Credentials `gh-finguard`, `gh-vestalign`, `dokploy-backups-rw`, `gh-backup-freshness-ro` expire 2027-12-09; renewal reminder 2027-11-09 |
| Open | Count-comparison restore drill for VestAlign and one for FinGuard; UptimeRobot DOWN/UP test alerts; calendar reminders for the Dokploy API keys and R2 tokens | First monthly maintenance |

## VeriTier platform preparation (2026-12-10, brief `brief-veritier-platform-prep.md`)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-027 | The shared platform reserves a third app, VeriTier, before its repository exists: subnet `10.91.0.0/24`, network `veritier-db-net` (fixed name, alias `pg` on `postgres`), database and role `veritier` (login only, no extensions, `CONNECT` and schema `public` revoked from `PUBLIC`), backup prefix `postgres/veritier/` (checked by `backup-freshness`, 4 prefixes), domain `veritier.marcosoria.dev`, Entra tenant `veritierid`. `bootstrap.sql` now needs three passwords. `apps/veritier/`, its drift entry, DNS and the Dokploy service wait for the app's generated compose and images. New apps follow `docs/runbooks/add-app.md` | Extends INF-D-003 and INF-D-004. Reserving at the first deploy was rejected: the platform restart is then done in a quiet window, not during a deploy |
| INF-D-028 | Adding a database network recreates the `postgres` container. That is a controlled restart in a maintenance window (`docs/runbooks/veritier-prep.md`): pre-checks (both apps 8/8, fresh backups by hand, baseline), redeploy `platform`, bootstrap, backup job, `backup-freshness` 4/4, post-restart checklist. The owner sets `BACKUP_FRESHNESS_ENABLED=false` before the merge that adds the prefix and back to `true` after the first `veritier` backup and a manual run with 4/4 | The apis reconnect on their own; the data volume is untouched |
| INF-D-029 | VeriTier platform preparation executed in a maintenance window (2026-12-10, `docs/runbooks/veritier-prep.md`): `veritier-db-net` attached to `postgres`, database and role `veritier` created (least privilege verified: `CONNECT` matrix diagonal only, owner `veritier`), daily backup to `postgres/veritier/` (keep 8), `backup-freshness` 4/4, Entra external tenant `veritierid` with app registrations "VeriTier API" and "VeriTier Web". Both apps unchanged: same SHAs before and after the window | Executes INF-D-027 and INF-D-028. Next: VeriTier first deploy, `docs/runbooks/add-app.md` Part B |

## Restore drill with row counts (2026-12-13, brief `brief-restore-drill-counts.md`)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-030 | Restore drills run `scripts/restore-drill.sh` on the VPS (`sudo bash`). `receipt` takes, from one `REPEATABLE READ` snapshot of the live database, the server version, extensions (`name\|version`) and an exact `count(*)` per base table in every non-system schema; schemas matching `--volatile-schema-regex` (default `^wolverine`) are information only. `verify` restores into `<app>_verify` only (allow-list `finguard`, `vestalign`, `veritier`; refused if it exists, if the artifact is empty or fails `gzip -t`, or if the receipt is for another database) with `gzip -dc \| pg_restore --no-owner --no-acl --exit-on-error --single-transaction`. A missing or different extension or table count is a MISMATCH. MATCH with `--drop-on-match` drops the scratch database; MISMATCH or any error keeps it and exits 1. The container is the one `postgres`-labelled container on `--pg-network` (default `finguard-db-net`), minus names with `dokploy`; exactly one, or exit 1. SQL runs as `postgres` over the local socket, no passwords; output holds names and counts only. Results go to `docs/operating-state.md`, "Restore drills" | Supersedes the manual steps of INF-D-017 (same scratch database rule; `--clean --if-exists` dropped, the target is always new). The receipt is taken right before the manual backup, with no deploy in between |
| INF-D-031 | `scripts/tests/restore-drill.test.sh` builds a fixture database (two schemas, a `wolverine`-like schema, `vector`) in the platform image pinned by digest, on its own uniquely named network, and checks MATCH and drop, MISMATCH and keep, the three refusals and a volatile-only change. CI job `restore-drill` runs it and shellcheck (pinned by digest); no secrets. `*.sh` are checked out with LF (`.gitattributes`) | |

## December restore drills and alert test (2026-12-14, docs only)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-032 | Restore drills with `scripts/restore-drill.sh` executed on 2026-12-14 for `finguard` (15 tables, 38 rows, restore 1 s) and `vestalign` (11 tables, 951 rows, restore 0 s): both `RESULT: MATCH`, scratch databases dropped. Object keys and sizes in `docs/operating-state.md`, "Restore drills". The count comparison left open by INF-D-017 is closed | Executes INF-D-030. Next drills: after any change to the backup setup, and `veritier` once it holds data |
| INF-D-033 | UptimeRobot alert chain tested on 2026-12-14 with a temporary monitor on an API route that returns 404: DOWN and UP emails received, detection time 1 min; the temporary monitor was deleted. Gate B8 alert part closed | `docs/runbooks/v3-ops.md`, B8 |

## App platform contract v6 (2026-12-22, docs only)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-034 | The app platform contract moves from FinGuard (v5, final for Phase 6) to this repository as v6, covering FinGuard, VestAlign and VeriTier; per-app status lives in each app repository | `docs/app-platform-contract.md`. Rows 1–16 are required before Part B of `docs/runbooks/add-app.md`; rows 17–18 are its exit gate |

## VeriTier Compose file (2026-12-22, brief `brief-veritier-first-deploy.md`)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-035 | `apps/veritier/docker-compose.yml` is derived from VeriTier's generated Compose file at `c366670a879845f91206d6e42c4bfa8f459d0d20`, with the platform shape of INF-D-005: images by repository and `IMAGE_TAG`, `pull_policy: always`, `mem_limit` api 512m / web 64m, logging `local`, network `app` `10.91.0.0/24`, external `veritier-db-net` on the `api` only, every variable `${VAR:?}` (the generated file allows an empty `TRUSTED_PROXY_CIDR`). Differences from VestAlign: no `ASPNETCORE_FORWARDEDHEADERS_ENABLED`, no `AUTH_MODE`, no `ENTRA_REDIRECT_URI`. The drift check covers it with nothing ignored | VeriTier's api sets its trusted proxies itself and that variable would clear them (its ADR-0006). Its `web` has no such mode switch and derives the redirect URIs from its own origin (its ADR-0007). An empty `TRUSTED_PROXY_CIDR` would put every visitor in one rate limit. First deploy: `docs/runbooks/veritier-first-deploy.md` |
| INF-D-036 | For new apps, from VeriTier on, `DOKPLOY_COMPOSE_ID` is a secret of the `production` environment, not a variable, and that environment accepts deployments from `main` only | GitHub prints variables in public logs. Supersedes the `DOKPLOY_COMPOSE_ID` part of INF-D-012 for new apps; FinGuard and VestAlign keep the variable |

## VeriTier first deploy (2026-12-22, docs only)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-037 | VeriTier is live at `veritier.marcosoria.dev` with release `c366670a879845f91206d6e42c4bfa8f459d0d20`: first deploy by hand and first CI deploy, both `verify-release` 8/8. The first automatic deploy after a merge (`6faef5343fe11575f01119266117d0c57a7596de`) and the rollback to `c366670…` and back to `main` also passed 8/8. Networks as designed and no port bindings; the rate limit tells visitors apart; memory at rest api 66 MiB, web 5 MiB. Restore drill `RESULT: MATCH (1 tables, 1 rows, restore 0 s)`, freshness 4/4, monitor DOWN and UP received | Executes INF-D-035 and INF-D-036 with `docs/runbooks/veritier-first-deploy.md`; receipts in `docs/operating-state.md`. The drill is repeated when the database holds customer files |

## VeriTier document hash key (2026-12-22, for VeriTier Brief #05)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-038 | VeriTier's `api` gets the required variable `VERITIER_DOCUMENT_HASH_KEY` as `DocumentHash__Key`. Order: the value in Dokploy, then this file, then the app's release. The drift check ignores the key until VeriTier's `main` has it | VeriTier ADR-0009. The app deploys on every merge and does not start without the key; the running release ignores it. The key is never rotated |

## VeriTier demo data and database connections (2026-12-23)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-039 | VeriTier's restore drill repeated with data, on release `bfecb0131d9dfc4cd7332953c2c8c4bdc80771c2`: `RESULT: MATCH (10 tables, 3076 rows, restore 0 s)`, scratch database dropped. The database holds 202 customer files, 200 of them created by its seed command | Closes the repetition left open by INF-D-037. Object key and size in `docs/operating-state.md`, "Restore drills" |
| INF-D-040 | Each app process opens at most 20 connections to the shared PostgreSQL server: `Maximum Pool Size=20` in the connection string, or the app's own default. A higher value needs a measurement and a check of the total | The default of Npgsql is 100 per process, the whole `max_connections` of the server, so a peak in one app could leave the others without connections. VeriTier's CI showed it (its VT-D-100). Three apps and VeriTier's seed command add up to 80. Contract row 6. VeriTier has the limit; FinGuard and VestAlign are an open item |

## VeriTier end of Phase 3 (2026-12-24 UTC)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-041 | VeriTier's restore drill repeated on release `6d1a4bc75c40d3056c080b0ec7a448a1832f517a`, whose schema has three new tables: `RESULT: MATCH (13 tables, 3254 rows, restore 0 s)`, scratch database dropped. After any restore of `veritier`, an Admin also runs the audit check of the app with the newest head from before the backup | The drill compares counts; the app's check compares contents (`docs/runbooks/audit-check.md` in the VeriTier repository). The heads are kept outside the VPS and its backups. Object key and size in `docs/operating-state.md`, "Restore drills" |

## VeriTier v1.0.0 (2026-12-25)

| ID | Decision | Notes |
| --- | --- | --- |
| INF-D-042 | VeriTier's development is closed with release `431fc1e79c31163d4749701fbdb995b3502133b8`, tagged `v1.0.0`; `verify-release` 8/8 and the production section of its manual smoke passed. It gets monthly maintenance only. Its restore drill is repeated at the first one, because its schema has new tables since INF-D-041 | A rollback goes no further back than `44c942c3a4b5dfd9a1c3ce8a0cdde85ffb8b3ca6` (`docs/runbooks/release.md` in the VeriTier repository) |
