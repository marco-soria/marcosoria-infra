# marcosoria-infra

Shared platform of the VPS that hosts [FinGuard](https://github.com/marco-soria/finguard) and
[VestAlign](https://github.com/marco-soria/vestalign) behind Dokploy's Traefik:

| Path | What Dokploy runs |
| --- | --- |
| `platform/postgres/docker-compose.yml` | One PostgreSQL 18 server (pgvector), one database and one login role per app |
| `apps/finguard/docker-compose.yml` | FinGuard `api` + `web` on `finguard.marcosoria.dev` |
| `apps/vestalign/docker-compose.yml` | VestAlign `api` + `web` on `vestalign.marcosoria.dev` |

Images come from GHCR: Dokploy runs the moving `main` tag; rollback and pinning by full SHA (INF-D-013). Nothing is
built on the VPS. This repository holds no secrets:
each Compose file reads its values from Dokploy's environment (`.env.example` lists them).

- Deploy and bootstrap: [docs/runbooks/v2-deploy.md](docs/runbooks/v2-deploy.md)
- CI deploys, backups and monitoring: [docs/runbooks/v3-ops.md](docs/runbooks/v3-ops.md)
- Restore drill: [docs/runbooks/restore-drill.md](docs/runbooks/restore-drill.md); Traefik redirect:
  [docs/runbooks/traefik.md](docs/runbooks/traefik.md); monthly checklist:
  [docs/runbooks/maintenance.md](docs/runbooks/maintenance.md)
- Tailscale policy: [tailscale/](tailscale/README.md)
- Decisions: [docs/decisions.md](docs/decisions.md)
- Check a release: `pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <40 hex>` (add
  `-WaitSeconds 300` to wait for a deploy)

Status: V3. A merge to each app's `main` deploys through Tailscale and is verified by SHA; databases and Dokploy are
backed up daily to Cloudflare R2 with a freshness check; UptimeRobot watches `/health`.
