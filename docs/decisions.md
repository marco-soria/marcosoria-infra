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
