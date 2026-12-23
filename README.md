# marcosoria-infra

Shared platform of the VPS that hosts [FinGuard](https://github.com/marco-soria/finguard),
[VestAlign](https://github.com/marco-soria/vestalign) and [VeriTier](https://github.com/marco-soria/veritier) behind
Dokploy's Traefik:

Status: **V1–V3 done, in operation** (2026-12-09). Current state: [docs/operating-state.md](docs/operating-state.md).

## What runs here

| Component | Compose file | Hostname | How it is deployed |
| --- | --- | --- | --- |
| Platform PostgreSQL 18 (pgvector), one database and one login role per app | `platform/postgres/docker-compose.yml` | internal only (`pg`) | Owner in Dokploy, image pinned by digest ([v2-deploy](docs/runbooks/v2-deploy.md)) |
| FinGuard `api` + `web` | `apps/finguard/docker-compose.yml` | `finguard.marcosoria.dev` | CI on merge to `main`: Tailscale + Dokploy API, verified by SHA ([v3-ops](docs/runbooks/v3-ops.md)) |
| VestAlign `api` + `web` | `apps/vestalign/docker-compose.yml` | `vestalign.marcosoria.dev` | CI on merge to `main`: Tailscale + Dokploy API, verified by SHA ([v3-ops](docs/runbooks/v3-ops.md)) |
| VeriTier `api` + `web` | `apps/veritier/docker-compose.yml` | `veritier.marcosoria.dev` | CI on merge to `main`: Tailscale + Dokploy API, verified by SHA ([first deploy](docs/runbooks/veritier-first-deploy.md)) |

Images come from GHCR: Dokploy runs the moving `main` tag; rollback and pinning by full SHA (INF-D-013). Nothing is
built on the VPS. This repository holds no secrets:
each Compose file reads its values from Dokploy's environment (`.env.example` lists them).

## Runbooks and records
- **Monthly maintenance** (owner, calendar reminder): [docs/runbooks/maintenance.md](docs/runbooks/maintenance.md)
- Operating state (versions, limits, backups, credential expiry, open items):
  [docs/operating-state.md](docs/operating-state.md)
- App platform contract (what every app must provide): [docs/app-platform-contract.md](docs/app-platform-contract.md)
- Deploy and bootstrap: [docs/runbooks/v2-deploy.md](docs/runbooks/v2-deploy.md)
- CI deploys, rollback, backups and monitoring: [docs/runbooks/v3-ops.md](docs/runbooks/v3-ops.md)
- Restore drill: [docs/runbooks/restore-drill.md](docs/runbooks/restore-drill.md)
- Adding an app (platform first, then the first deploy): [docs/runbooks/add-app.md](docs/runbooks/add-app.md);
  VeriTier's platform window: [docs/runbooks/veritier-prep.md](docs/runbooks/veritier-prep.md) and first deploy:
  [docs/runbooks/veritier-first-deploy.md](docs/runbooks/veritier-first-deploy.md)
- Traefik redirect: [docs/runbooks/traefik.md](docs/runbooks/traefik.md)
- Tailscale policy: [tailscale/](tailscale/README.md)
- Decisions: [docs/decisions.md](docs/decisions.md)
- Check a release: `pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <40 hex>` (add
  `-WaitSeconds 300` to wait for a deploy)

A merge to each app's `main` deploys through Tailscale and is verified by SHA; databases and Dokploy are backed up
daily to Cloudflare R2 with a freshness check; UptimeRobot watches `/health`.
