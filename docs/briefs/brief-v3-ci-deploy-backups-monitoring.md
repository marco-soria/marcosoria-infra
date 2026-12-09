# Brief V3 — Private CI deploys, backups with a tested restore, and external monitoring

V2 is done: both apps live on `ms-prod-1`, 8/8 `verify-release` each. V3 makes the platform operable without you at
the keyboard: a merge to `main` deploys itself through Tailscale and proves the live SHA; both databases and Dokploy
itself are backed up to Cloudflare R2 and one restore is proven; an external monitor alerts you. Reference: your
notes 09–13 (Project only).

Three parts, three places:
| Part | Where | Who |
| --- | --- | --- |
| A1 | `marcosoria-infra` (Claude Code) | agent |
| A2 | `finguard` (Claude Code) | agent |
| A3 | `vestalign` (paste the spec into the VestAlign project) | VestAlign's agent |
| B | Tailscale, Dokploy, GitHub, Cloudflare R2, UptimeRobot | you (Spanish runbook at the end) |

Order: **B1–B3 first** (credentials exist before workflows use them), then A1/A2/A3 merged, then B4–B8.

---

## Shared decisions (all parts)
| Topic | Decision | Rejected |
| --- | --- | --- |
| Deploy trigger | Each app's `images.yml` gets a final `deploy` job, after the push and only on `workflow_run` from `main` (not on manual dispatch unless an input `deploy: true`). Concurrency group `ms-prod-<app>`, `cancel-in-progress: false` | A separate deploy repo/workflow |
| Head-of-main gate | Before deploying, the job checks the commit is still the head of `main`; otherwise it skips (a newer run will deploy) | Deploying stale runs |
| Network path | `tailscale/github-action` with an OAuth client, tag `tag:ci`, ephemeral node; ACL: `tag:ci` may reach only `ms-prod-1:3000` (tests deny 22 and 5432) | Public Dokploy webhook |
| Dokploy call | `POST http://ms-prod-1:3000/api/compose.deploy` with the app's `composeId` and an API key per app repo (`DOKPLOY_API_KEY` secret, with expiry) | Shared key across repos |
| Image tag | Dokploy env `IMAGE_TAG=main` (moving tag, `pull_policy: always`); **rollback** = set `IMAGE_TAG` to a previous full SHA in Dokploy and redeploy, then back to `main` (supersedes D-501's "manual SHA" for normal deploys) | CI editing Dokploy env vars through the API |
| Verification | The job checks out `marco-soria/marcosoria-infra` at a pinned commit and runs `scripts/verify-release.ps1 -Url <APP_URL> -Sha <full sha> -WaitSeconds 300` (polls until the SHA matches and `/health` is 200, then the 8 checks). The job fails otherwise; receipt in the job summary | Trusting "API accepted" |
| Secrets / variables per app repo | Secrets `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`, `DOKPLOY_API_KEY`; variables `DEPLOY_ENABLED` (`true` to deploy), `DOKPLOY_HOST` (`ms-prod-1`), `DOKPLOY_COMPOSE_ID`, `APP_URL`; all in a GitHub environment `production` | |
| Backups | Cloudflare R2 bucket `ms-prod-backups` (private, Standard), token Object Read & Write for that bucket only, with expiry; **bucket lock 7 days, keep 8 daily**. Dokploy: destination R2 (`auto` region) → Compose `platform` → Backups: two jobs (database `finguard`, database `vestalign`, superuser), daily 08:00 UTC, prefixes `postgres/finguard/` and `postgres/vestalign/`; Web Server backup daily 08:30 UTC to `dokploy/` **with encryption key** | Volume snapshots only |
| Backup freshness | `marcosoria-infra` workflow `backup-freshness.yml` (daily 12:00 UTC + manual): with a **read-only** R2 token, fails if the newest object under each prefix is older than 26 h or empty; GitHub emails you on failure | Trusting the schedule |
| Restore proof | One drill per database into `<db>_verify` (never the live db), compare row counts with a pre-backup receipt, drop the scratch db; recorded in `docs/runbooks/restore-drill.md` with the date | |
| Monitoring | UptimeRobot (free): HTTPS keyword-free monitors on `https://<app>/health` for both apps, 5-minute interval, alert by email; DOWN and UP test alerts confirmed | Self-hosted monitor on the same VPS |
| Memory | Raise FinGuard api `mem_limit` to **768m** (it sat at 330 MiB of 512 at rest on the VPS, 64 %); others unchanged | |
| Traefik redirect | The HTTP→HTTPS entrypoint redirect added by hand in Dokploy's `traefik.yml` (V2) is documented in `marcosoria-infra/docs/runbooks/traefik.md` with the exact snippet; covered by the Web Server backup | Leaving it undocumented |

---

## Part A1 — `marcosoria-infra` (Claude Code)
Prompt: `Read docs/briefs/brief-v3-ci-deploy-backups-monitoring.md and execute Part A1. Present your plan first and wait for my approval.`
Branch `feat/v3-ops`; PR title `feat: add deploy verification polling, backup freshness checks and operations runbooks`.
1. `verify-release.ps1`: add `-WaitSeconds` (poll version + health until match or timeout), keep the 8 checks; Pester tests for the polling with mocked HTTP.
2. `.github/workflows/backup-freshness.yml` + `scripts/backup-freshness.ps1` (S3 API listing via a pinned tool or the AWS CLI preinstalled on runners; read-only R2 credentials from secrets `R2_RO_ACCESS_KEY_ID`, `R2_RO_SECRET_ACCESS_KEY`, variable `R2_ENDPOINT`, bucket `ms-prod-backups`; prefixes as above; threshold 26 h; size > 0). Tests with sample listings.
3. `tailscale/policy.hujson`: the ACL as documentation-as-code (owners → all; `tag:ci` → `ms-prod-1:3000` only; tests that deny `ms-prod-1:22`, `ms-prod-1:5432`); README says it is pasted by the owner.
4. `apps/finguard/docker-compose.yml`: api `mem_limit: 768m`.
5. Runbooks: `docs/runbooks/v3-ops.md` (the Part B steps in English), `restore-drill.md`, `traefik.md`, `maintenance.md` (monthly checklist from note 13: backups fresh, disk/RAM, `apt` updates, reboot check, Dokploy release notes before upgrades, verify both apps).
6. `docs/decisions.md`: INF IDs for the shared decisions above.
Tests: Pester (verify polling, freshness classification), actionlint, compose config. Never call R2, Tailscale or Dokploy.

## Part A2 — `finguard` (Claude Code)
Prompt: `Read docs/briefs/brief-v3-ci-deploy-backups-monitoring.md and execute Part A2. Present your plan first and wait for my approval.`
Branch `feat/vps-deploy`; PR title `ci: deploy to the VPS through Tailscale and verify the live release`.
1. `images.yml`: `deploy` job as in "Shared decisions" (environment `production`, `if: vars.DEPLOY_ENABLED == 'true'`, head-of-main gate, Tailscale action pinned by SHA with current docs, Dokploy call with `curl --fail-with-body`, verification via the infra repo script at a pinned commit, receipt in the summary). Actions pinned by SHA; actionlint.
2. Docs: `docs/runbooks/vps-deploy.md` (how a deploy runs, how to roll back by SHA in Dokploy), contract "FinGuard status" row 14 → deployment step met; README "Live demo" back to `https://finguard.marcosoria.dev` (VPS); decisions delta.
3. No secrets or ids in files. Never run workflows.

## Part A3 — spec for VestAlign (paste into the VestAlign project)
```text
FinGuard planning — V3 spec for VestAlign (same as FinGuard Part A2)
Add a `deploy` job to images.yml: runs after the push on workflow_run from main (manual dispatch only with input
deploy: true), environment `production`, if vars.DEPLOY_ENABLED == 'true', concurrency group ms-prod-vestalign with
cancel-in-progress false, head-of-main gate (skip if the commit is no longer the head of main), Tailscale GitHub
action with an OAuth client and tag:ci (ephemeral), then POST http://ms-prod-1:3000/api/compose.deploy with
DOKPLOY_COMPOSE_ID and the DOKPLOY_API_KEY secret (curl --fail-with-body), then check out marco-soria/marcosoria-infra
at a pinned commit and run scripts/verify-release.ps1 -Url $APP_URL -Sha <full sha> -WaitSeconds 300; receipt in the
job summary. Secrets: TS_OAUTH_CLIENT_ID, TS_OAUTH_SECRET, DOKPLOY_API_KEY. Variables: DEPLOY_ENABLED,
DOKPLOY_HOST=ms-prod-1, DOKPLOY_COMPOSE_ID, APP_URL. Actions pinned by SHA, actionlint clean. Dokploy keeps
IMAGE_TAG=main; rollback = set IMAGE_TAG to a previous full SHA in Dokploy and redeploy. Update contract status row 14
and the README live link. No secrets or ids in files.
```

---

## Part B — Runbook del dueño

**B1 · Tailscale.** Admin console → Access controls: pega `tailscale/policy.hujson` (tras el merge de A1, o el
borrador del PR) **reemplazando** el allow-all; corre sus tests. Settings → OAuth clients → nuevo cliente con scope
`auth_keys` (write) y tag `tag:ci` → guarda ID y secreto en tu gestor. Gate: los tests de la política pasan
(`tag:ci` llega a 3000, no a 22 ni 5432).

**B2 · Dokploy.** Settings → API keys: crea **dos** claves (`gh-finguard`, `gh-vestalign`) con expiración (por ejemplo
6 meses, anota la fecha en tu calendario). Copia el `composeId` de cada servicio (está en la URL del servicio).
En el servicio de cada app cambia `IMAGE_TAG` a `main` (no redesplegues todavía).

**B3 · GitHub (en `finguard` y en `vestalign`).** Settings → Environments → `production` → secrets
`TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`, `DOKPLOY_API_KEY` (la de su app); variables `DOKPLOY_HOST=ms-prod-1`,
`DOKPLOY_COMPOSE_ID`, `APP_URL` (`https://finguard.marcosoria.dev` / `https://vestalign.marcosoria.dev`),
`DEPLOY_ENABLED=false` por ahora. Usa `gh secret set … --env production` o la web; nunca pegues valores en chats.

**B4 · Merge de A1, A2 y A3**, luego `DEPLOY_ENABLED=true` en ambos repos. Gate: un commit pequeño en cada `main`
(por ejemplo un cambio de docs) dispara `images.yml` → `deploy` verde con el recibo en el summary; `/version.json`
muestra el nuevo SHA. **Rollback de prueba (una app):** en Dokploy `IMAGE_TAG=<SHA anterior>` → Deploy →
`verify-release` con ese SHA → vuelve a `main` → Deploy.

**B5 · R2.** Cloudflare → R2 → bucket `ms-prod-backups` (privado, Standard). Token **Object Read & Write** solo para ese
bucket, con expiración (Dokploy); otro token **Object Read** (GitHub, freshness). Bucket lock **7 días** sin prefijo.
Gate: los dos tokens en tu gestor; el lock activo.

**B6 · Backups en Dokploy.** Settings → S3 Destinations → R2 (región `auto`, endpoint de tu cuenta) → **Test**.
Compose `platform` → Backups: dos jobs (bases `finguard` y `vestalign`, prefijos `postgres/finguard/` y
`postgres/vestalign/`, diario 08:00 UTC, keep 8). Web Server → Backups: diario 08:30 UTC, prefijo `dokploy/`,
**Include encryption key**. Lanza cada backup una vez a mano. En `marcosoria-infra` → environment o repo: secrets
`R2_RO_ACCESS_KEY_ID`, `R2_RO_SECRET_ACCESS_KEY`, variable `R2_ENDPOINT`; ejecuta `backup-freshness` a mano.
Gate: tres objetos no vacíos en R2 y `backup-freshness` verde.

**B7 · Simulacro de restauración** (una base, por ejemplo `finguard`; sigue `restore-drill.md` y tu nota 12): recibo
de conteos antes del backup manual → restaurar ese objeto exacto en `finguard_verify` → comparar → borrar solo
`finguard_verify` → `verify-release` de la app en verde. Gate: recibo guardado con UTC, clave del objeto y conteos.

**B8 · Monitoreo.** UptimeRobot: dos monitores HTTPS a `/health` (5 min) con alerta por email; prueba una alerta
DOWN y UP. Agenda el mantenimiento mensual (`maintenance.md`). Además, **R-74 pendiente:** sube en VestAlign un
prospecto de ~9 MB (debajo del límite) y anota cuánto tardó; si pasa de ~40 s, me avisas.

**Qué me traes:** gates B1–B8, los dos recibos de deploy del CI, el recibo del restore y el tiempo de la subida de 9 MB.

---

## Decisions delta (session 55: V2 closed, V3 planning)
| ID | Decision | Notes |
| --- | --- | --- |
| D-502 | V2 closed: both apps live on `ms-prod-1` (FinGuard `057c8fd…`, VestAlign `c2bb5ce…`), verify-release 8/8 each, networks and ports as designed, real-IP rate limiting proven (R-69 closed) | Owner report 2026-12-09 |
| D-503 | HTTP→HTTPS redirect configured on Traefik's `web` entrypoint in Dokploy's `traefik.yml`; documented in `marcosoria-infra` | Manual change in V2 |
| D-504 | CI deploy per app repo after the image push, through Tailscale (`tag:ci` → `ms-prod-1:3000` only) and Dokploy's API, verified by SHA + health with the infra repo script | Notes 09–10 |
| D-505 | Dokploy `IMAGE_TAG=main`; rollback by full SHA; supersedes D-501 for normal deploys | |
| D-506 | Backups: R2 `ms-prod-backups`, daily per database + Dokploy Web Server with encryption key, lock 7 d / keep 8, freshness check in GitHub Actions, one restore drill per database | Notes 11–12 |
| D-507 | UptimeRobot on `/health` for both apps; monthly maintenance checklist | Note 13 |
| D-508 | FinGuard api `mem_limit` 768m (330 MiB at rest on the VPS) | Watch in maintenance |
| R-74 | Still open: 11 MB was rejected by the API (413) as designed; a ~9 MB upload time through Traefik is measured in B8 | |
