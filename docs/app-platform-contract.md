# App platform contract — apps on `ms-prod-1` (v6, 2026-12-22; row 6 amended 2026-12-23)

What every app on the VPS must provide (INF-D-034). It supersedes the joint contract v5 in FinGuard
(`docs/vps-joint-deploy-contract.md`, final for Phase 6), which keeps the history. IDs `INF-D-NNN` are in
[`decisions.md`](decisions.md); `D-NNN` and `ADR-NNNN` are FinGuard's.

## Changes from v5
| Change | Why |
| --- | --- |
| Owner moves from FinGuard to `marcosoria-infra`; title covers every app on the VPS | The platform now covers 3 apps (VeriTier prepared, not deployed); FinGuard is in maintenance |
| "Open for Phase 6" becomes "Resolved platform choices" | All of them were decided and are running (list below) |
| VeriTier added: path, subnet, DB network, identity | Third app |
| DNS stated: records are **DNS only** | v5 said nothing (`docs/runbooks/add-app.md`, B3, has the reasons) |
| Images: Dokploy runs the moving `main` tag; full SHA for the first deploy, rollback and pinning | v5 said immutable SHA tag only; changed by INF-D-013 |
| Row 8: JSON console logs required for new apps from the first slice | FinGuard's "Partly" status was the lesson |
| Row 9: SPA redirect URIs per framework and MSAL v5 redirect bridge | React/Vite dev port differs from Angular's |
| Row 11: "pnpm for the SPA build" (any framework) | v5 said Angular |
| Row 12: initial `mem_limit` api 512m, web 64m | Initial values of the infra compose files (INF-D-005) |
| Rows 17–18 added: deploy verification and operational acceptance | What Phase 6 proved, now required for every app |
| Per-app status tables leave the contract; each app keeps its own (FinGuard and VestAlign: `docs/vps-joint-deploy-contract.md`) | One contract, many apps |

## Paths to the VPS
- FinGuard: local → Azure (archived as `v1.0.0-azure`) → VPS (`v2.0.0-vps`).
- VestAlign: local → VPS.
- VeriTier: local → VPS. The walking skeleton is deployed before feature work (its Phase 1).

## Shape of the deployment
- One Ubuntu LTS VPS (`ms-prod-1`, 8 GB x86) running Docker; Dokploy with its Traefik terminates TLS
  (Let's Encrypt). Panel, SSH and the CI control path only over Tailscale.
- One subdomain per app under `marcosoria.dev`; Cloudflare records are **DNS only** (grey cloud), A record, no AAAA.
- One PostgreSQL 18 server (`pgvector/pgvector:pg18-trixie` by digest), one database and one login role per app,
  roles never superusers, `REVOKE CONNECT, TEMPORARY ... FROM PUBLIC`. Extensions are created only by the bootstrap,
  per app (VestAlign: `vector`; others: none).
- Networks per app:

| App | App network subnet | DB network | Domain |
| --- | --- | --- | --- |
| FinGuard | `10.89.0.0/24` | `finguard-db-net` | `finguard.marcosoria.dev` |
| VestAlign | `10.90.0.0/24` | `vestalign-db-net` | `vestalign.marcosoria.dev` |
| VeriTier | `10.91.0.0/24` | `veritier-db-net` | `veritier.marcosoria.dev` |
| next app | `10.92.0.0/24` | `<app>-db-net` | `<app>.marcosoria.dev` |

The three apps are live; VeriTier since 2026-12-22 (INF-D-037).

- `web` joins its app network and `dokploy-network`; `api` joins its app network and its DB network. The Dokploy
  Domains tab adds `dokploy-network` and the Traefik labels to `web` only; the Compose file does not declare them.
- Dokploy settings: auto-deploy off, Isolated Deployments off. No `ports` and no `container_name`.
- Each app is its own Dokploy Compose service, deployed from `marcosoria-infra/apps/<app>/docker-compose.yml`.
  Images are pulled from public GHCR packages; nothing is built on the VPS. Normal deploys run the moving `main` tag
  (`pull_policy: always`); the first deploy, rollback and pinning use the full-SHA tag (INF-D-013).

## What each app must provide
| # | Requirement |
| --- | --- |
| 1 | Aspire AppHost that publishes to Docker Compose (`Aspire.Hosting.Docker` aligned with the Aspire version), dashboard off, database as an external connection string |
| 2 | One entry container `web` (nginx-unprivileged): SPA at `/`, forwards `/api/` (versioned), `/health`, `/alive` to `api:8080`; security headers; only `web` is reached by the proxy; no host ports |
| 3 | All configuration from environment variables; no secrets or tenant/client ids in images or the repo; `deploy/compose/.env.example` with placeholders |
| 4 | `/health` (readiness, checks the database) and `/alive` (liveness): anonymous, `no-store`, never calling an external service |
| 5 | Migrations at startup under a PostgreSQL advisory lock; idempotent; additive (expand/contract) |
| 6 | Own database and role; connection string from env with `Timeout=5`. Each process opens at most 20 connections: `Maximum Pool Size=20`, in the connection string or as the app's default (INF-D-040) |
| 7 | Two proxies in a row: nginx takes the client IP from `X-Forwarded-For` only from `TRUSTED_PROXY_CIDR` (the `dokploy-network` subnet) and sends the api one value, replacing the header; the api trusts only its app subnet, `ForwardLimit = 1` |
| 8 | JSON console logs outside Development from the first slice (FinGuard: still plain text, open item D-513); OTLP endpoint from env, exporter optional; no personal data or financial values in logs |
| 9 | JWT bearer against the app's own Entra External ID tenant (authority, audience, scope from env); dev-only auth that cannot be enabled outside Development. SPA redirect URIs registered for the local dev origin of its framework and for the VPS origin; an app that uses the MSAL Browser v5 redirect bridge page registers that page (FinGuard and VestAlign do not use one; they register the origin) |
| 10 | SPA runtime config from `runtime-config.json` written at container start (API base same origin, Entra ids) |
| 11 | Non-root images; base images pinned by digest; multi-stage builds; pnpm for the SPA build |
| 12 | Memory: initial `mem_limit` api 512m, web 64m, adjusted by measurement (FinGuard api runs at 768m, INF-D-019); no model containers on the VPS; AI per app: off, precomputed offline, or a hosted API with its own ADR |
| 13 | Rate limits and request/upload size limits on by default |
| 14 | `images.yml` runs after CI succeeded on `main` (or by hand, where only `deploy: true` deploys); the deploy job (Tailscale + Dokploy API) is gated by the `production` environment and `DEPLOY_ENABLED` |
| 15 | Full commit SHA baked into both images (also as `org.opencontainers.image.revision`); `/version.json` (web) and `/api/v1/version` (api), anonymous, return only `{ "sha": "<40 chars>" }` |
| 16 | Build once, smoke the exact images, push an immutable full-SHA tag (never overwritten) and `main` on the same digest; record digests; `linux/amd64` |
| 17 | Deploy verification: `marcosoria-infra/scripts/verify-release.ps1` prints `RESULT: PASS (8/8)` for the expected SHA after every deploy: HTTPS redirect, certificate, both version endpoints, `/health`, `/alive`, anonymous `/api/v1/me` answers 401, CSP header |
| 18 | Operational acceptance before an app counts as live: daily backup job under `postgres/<app>/` and freshness green; restore drill with `RESULT: MATCH`, run once the database holds data; UptimeRobot monitor on `/health` (5 min, email) with a DOWN/UP test; `docs/operating-state.md` updated |

## Resolved platform choices (were "Open for Phase 6" in v5)
| v5 open item | Resolution |
| --- | --- |
| VPS provider and size; Dokploy vs Compose; Caddy vs Traefik | 8 GB x86 VPS (provider and plan as recorded in `docs/operating-state.md`), Dokploy with its Traefik (D-471, D-474) |
| AI options per app | FinGuard: precomputed offline (ADR-0023). VestAlign: precomputed offline (its own ADR-0010). VeriTier: off (no AI) |
| Backup target and schedule; uptime monitor | Cloudflare R2, daily dumps 08:00 UTC, keep 8, 7-day bucket lock; Dokploy Web Server backup daily 08:30 UTC, keep 8; freshness check daily 12:00 UTC (at most 26 h old); restore drills with count comparison (INF-D-015, INF-D-016, INF-D-030); UptimeRobot on `/health`, 5 min, email |
| One Compose project or several | One Dokploy Compose service per app, from `apps/<app>/` in this repo |

## Adding an app
Follow `docs/runbooks/add-app.md`: Part A (platform, before the app exists), Part B (first deploy, once images
exist in GHCR).
