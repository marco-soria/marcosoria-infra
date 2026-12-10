# Brief — VeriTier platform preparation (marcosoria-infra)

Platform preparation for a third app, VeriTier (no app repository yet). Branch `feat/veritier-platform-prep`.
PR title: `feat: reserve the shared platform for VeriTier (database, role, network, backups)`.

1. `platform/postgres/docker-compose.yml`: add network `veritier-db-net` (fixed `name:`, alias `pg` on the postgres
   service), like `finguard-db-net` and `vestalign-db-net`.
2. `platform/postgres/bootstrap.sql`: add role `veritier` (LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION,
   password from psql variable `:'veritier_password'`), database `veritier` OWNER `veritier`, REVOKE CONNECT ON
   DATABASE veritier FROM PUBLIC, and REVOKE ALL ON SCHEMA public FROM PUBLIC in the veritier database. No extensions.
   Keep it idempotent and update the summary query (roles, databases, CONNECT matrix via `has_database_privilege` for
   the three roles against the three databases, extensions per database).
3. `scripts/backup-freshness.ps1` and its tests: add prefix `postgres/veritier/` (4 prefixes).
4. Runbooks: `docs/runbooks/v2-deploy.md` bootstrap command with the third password prompt;
   `docs/runbooks/veritier-prep.md` (this maintenance window: pre-checks, redeploy platform, bootstrap, backup job,
   post-restart checklist); and a new `docs/runbooks/add-app.md`, a generic checklist in two parts:
   Part A (platform, before the app exists): reserve values, db network, bootstrap, backup job, freshness prefix.
   Part B (first deploy, once the app's images are in GHCR), in this order and modelled on what `v2-deploy.md` and
   `v3-ops.md` already did for FinGuard and VestAlign: `apps/<app>/docker-compose.yml` from the app's generated compose
   (app subnet, db network external, mem_limits, no host ports) and a check-drift entry; DNS record (DNS only, grey
   cloud, like the other apps) before attaching the domain; Dokploy compose service from the infra repo with env vars
   and domain; first deploy by hand with `IMAGE_TAG=<full sha>` and verify-release 8/8; then CI wiring: Dokploy API
   key `gh-<app>` (expiry aligned with the other keys), GitHub environment `production` in the app repo with the same
   secret and variable names the other apps use, then `DEPLOY_ENABLED=true` and one manual workflow run that must
   pass 8/8 (rollback keeps the existing rule: `DEPLOY_ENABLED=false` during a rollback); Tailscale: existing `tag:ci` policy is reused, no policy change; UptimeRobot monitor on `/health`; rollback
   drill; operating-state update. Describe names only, never values.
5. `docs/operating-state.md`: a "Reserved for VeriTier" section (subnet `10.91.0.0/24`, network `veritier-db-net`,
   database and role `veritier`, prefix `postgres/veritier/`, domain `veritier.marcosoria.dev`, Entra tenant
   `veritierid`) and the app as "not deployed".
6. `docs/decisions.md`: INF IDs for the reservation and the controlled restart.

Note: the planning brief said "proxied" for the DNS record by mistake. The existing records are DNS only: Traefik
issues the certificate with Let's Encrypt, and nginx `real_ip` trusts only `dokploy-network`.

Freshness timing (owner follow-up): `BACKUP_FRESHNESS_ENABLED=false` before the merge, back to `true` after the first
`veritier` backup and a manual freshness run (4/4).

Not now: `apps/veritier/` (needs the app's generated compose), check-drift entry, DNS, Dokploy service.

Tests: Pester for freshness (4 prefixes), compose config, bootstrap twice locally (idempotent) and the CONNECT matrix
shows each role can connect only to its own database. No pushes.
