# Operating state — `ms-prod-1`

> Update this file after every maintenance or platform change ([`maintenance.md`](runbooks/maintenance.md), last
> step). It is a dated snapshot without secrets, ids or public IPs; real values live in Dokploy, GitHub and the
> password manager.

**Snapshot date: 2026-12-09** (V3 close-out, brief `brief-32-phase-6-close-out.md`, INF-D-021 to INF-D-026).

## Host and platform

| Item | Value |
| --- | --- |
| VPS | `ms-prod-1`, netcup VPS 1000 G12.5, Manassas |
| OS | Ubuntu 24.04.5 |
| Docker | 28.5.0 |
| Dokploy | v0.31.8; its Traefik terminates TLS with Let's Encrypt and redirects HTTP to HTTPS ([`traefik.md`](runbooks/traefik.md)) |
| Tailscale | VPS tagged `tag:prod`; CI as `tag:ci` reaches `tag:prod:3000` only ([`tailscale/`](../tailscale/README.md)) |
| Host memory at rest | 1.9 GiB used of 7.7 GiB |

## Services

| Dokploy project / service | Hostname | Deployed by | `mem_limit` | Memory at rest |
| --- | --- | --- | --- | --- |
| `platform` / `postgres` (PostgreSQL 18, pgvector, pinned by digest) | internal only, `pg` | Owner, by hand from this repo | 1g | ~76 MiB |
| `finguard` / `api` | internal only | CI: Tailscale + Dokploy API, `IMAGE_TAG=main` | 768m (INF-D-019) | ~330 MiB |
| `finguard` / `web` | `finguard.marcosoria.dev` | same as `api` | 64m | — |
| `vestalign` / `api` | internal only | CI: Tailscale + Dokploy API, `IMAGE_TAG=main` | 512m | ~132 MiB |
| `vestalign` / `web` | `vestalign.marcosoria.dev` | same as `api` | 64m | — |
| Dokploy itself (incl. Traefik) | — | Dokploy installer | — | ~0.6 GiB |

Last verified releases (`verify-release`, 8/8): FinGuard `73b0e8ab892071fc75bbed640fb75bf4e45a2e2d`, VestAlign
`9e022e0c…`. Rollback by full SHA proven on FinGuard (`057c8fd…` and back to `main`).

## Networks

| Network | Subnet | Members |
| --- | --- | --- |
| `dokploy-network` | `10.0.1.0/24` | Traefik and each app's `web` (added by the Domains tab) |
| FinGuard `app` | `10.89.0.0/24` | FinGuard `web`, `api` |
| VestAlign `app` | `10.90.0.0/24` | VestAlign `web`, `api` |
| `finguard-db-net` | Docker default | FinGuard `api`, `postgres` (alias `pg`) |
| `vestalign-db-net` | Docker default | VestAlign `api`, `postgres` (alias `pg`) |

No service publishes `ports`. The real client IP reaches each api through two proxies (Traefik, then `web`); proven
by rate limiting (the 21st anonymous request from one IP gets 429, another IP gets 200).

## Backups (INF-D-015, INF-D-016)

| Item | Value |
| --- | --- |
| Bucket | Cloudflare R2 `ms-prod-backups`, private, Standard, bucket lock 7 days (no prefix) |
| Databases | `finguard` → `postgres/finguard/`, `vestalign` → `postgres/vestalign/`; daily 08:00 UTC, keep 8 |
| Dokploy Web Server | `dokploy/`, daily 08:30 UTC, with the encryption key, keep 8 |
| Freshness check | `backup-freshness.yml` daily 12:00 UTC: newest object per prefix non-empty and at most 26 h old; last result 3/3 |
| Restore drill | VestAlign restored into `vestalign_verify` (tables present); count comparison still open ([`restore-drill.md`](runbooks/restore-drill.md)) |

## Monitoring

UptimeRobot (free): HTTPS monitors on `https://finguard.marcosoria.dev/health` and
`https://vestalign.marcosoria.dev/health`, 5-minute interval, email alerts. GitHub emails a failed
`backup-freshness` run.

## Credentials with an expiry

| Credential | Used by | Stored in | Expires |
| --- | --- | --- | --- |
| Dokploy API key `gh-finguard` | FinGuard `images.yml` deploy job | `finguard` → environment `production` → secret `DOKPLOY_API_KEY` | 2027-12-09 |
| Dokploy API key `gh-vestalign` | VestAlign `images.yml` deploy job | `vestalign` → environment `production` → secret `DOKPLOY_API_KEY` | 2027-12-09 |
| R2 token `dokploy-backups-rw` (Object Read & Write, `ms-prod-backups` only) | Dokploy backups | Dokploy → Settings → S3 Destinations | 2027-12-09 |
| R2 token `gh-backup-freshness-ro` (Object Read, `ms-prod-backups` only) | `backup-freshness.yml` | `marcosoria-infra` → repository secrets `R2_RO_ACCESS_KEY_ID`, `R2_RO_SECRET_ACCESS_KEY` | 2027-12-09 |
| **Renewal reminder** | | Owner's calendar | **2027-11-09** (30 days before) |

### Renewal

Create the new credential first, switch to it, prove it, and only then revoke the old one.

- **`gh-finguard` / `gh-vestalign`.** Dokploy → Settings → API keys → create a key with the same name and a new
  expiry. In the app repo: `gh secret set DOKPLOY_API_KEY --env production` (it prompts for the value). Prove it:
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

## Reserved for VeriTier (INF-D-027)

VeriTier is **not deployed**: it has no app repository yet. The platform side is prepared in the maintenance window
of [`veritier-prep.md`](runbooks/veritier-prep.md). Its first deploy follows Part B of
[`add-app.md`](runbooks/add-app.md).

| Item | Reserved value | State |
| --- | --- | --- |
| App subnet (`app` network) | `10.91.0.0/24` | Reserved, used at the first deploy |
| Database network | `veritier-db-net` (alias `pg` on `postgres`) | In `main`; live after the window's redeploy (INF-D-028) |
| Database and role | `veritier` (login, no other attributes; no extensions; schema `public` owner only) | In `bootstrap.sql`; live after the window |
| Backup prefix | `postgres/veritier/`, daily 08:00 UTC, keep 8 | Checked by `backup-freshness` (4 prefixes); job created in the window |
| Domain | `veritier.marcosoria.dev` | Reserved, no DNS record yet |
| Entra tenant | `veritierid` | Reserved |

## Open items

- Restore drill with a count comparison for VestAlign, and one for FinGuard ([`restore-drill.md`](runbooks/restore-drill.md)).
- UptimeRobot DOWN/UP test alert ([`v3-ops.md`](runbooks/v3-ops.md), B8).
- Calendar reminders: credential renewal 2027-11-09; monthly maintenance.
- VeriTier platform window ([`veritier-prep.md`](runbooks/veritier-prep.md)), then this file updated (4/4).

Due at the first monthly maintenance.
