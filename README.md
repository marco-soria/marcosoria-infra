# marcosoria-infra

Shared platform of the VPS that hosts [FinGuard](https://github.com/marco-soria/finguard) and
[VestAlign](https://github.com/marco-soria/vestalign) behind Dokploy's Traefik:

| Path | What Dokploy runs |
| --- | --- |
| `platform/postgres/docker-compose.yml` | One PostgreSQL 18 server (pgvector), one database and one login role per app |
| `apps/finguard/docker-compose.yml` | FinGuard `api` + `web` on `finguard.marcosoria.dev` |
| `apps/vestalign/docker-compose.yml` | VestAlign `api` + `web` on `vestalign.marcosoria.dev` |

Images come from GHCR, pinned by full commit SHA; nothing is built on the VPS. This repository holds no secrets:
each Compose file reads its values from Dokploy's environment (`.env.example` lists them).

- Deploy and bootstrap: [docs/runbooks/v2-deploy.md](docs/runbooks/v2-deploy.md)
- Decisions: [docs/decisions.md](docs/decisions.md)
- Check a release: `pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <40 hex>`

Status: V2 (shared platform, manual deploys). V3 adds CI deploys, backups and monitoring. Until V3 there are no
backups: demo data only.
