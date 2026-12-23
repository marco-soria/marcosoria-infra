# Adding an app to `ms-prod-1`

A generic checklist for every app after FinGuard and VestAlign. It has two parts:

- **Part A** prepares the platform before the app exists.
- **Part B** is the first deploy, once the app's images are in GHCR.

The app must meet rows 1–16 of the [app platform contract](../app-platform-contract.md) before Part B starts. Rows
17–18 (deploy verification and operational acceptance) are the exit gate of Part B.

Each step follows what [`v2-deploy.md`](v2-deploy.md) and [`v3-ops.md`](v3-ops.md) did for the first two apps.
`<app>` is the lowercase app name, for example `veritier`.

This file holds names only. Real values (passwords, keys, ids, IPs) live in the password manager, Dokploy and GitHub.
**Never paste them into a chat, issue, PR or screenshot.**

## Part A · Platform (before the app exists)
Repository changes (A1–A5) go in one PR. A6 is the owner's maintenance window after the merge. Example:
[`veritier-prep.md`](veritier-prep.md).

| Step | What | Where |
| --- | --- | --- |
| A1 | Reserve the values | `docs/operating-state.md`, `docs/decisions.md` |
| A2 | Database network | `platform/postgres/docker-compose.yml` |
| A3 | Role and database | `platform/postgres/bootstrap.sql`, `docs/runbooks/v2-deploy.md` |
| A4 | Backup freshness prefix | `scripts/backup-freshness.ps1`, its tests, `docs/runbooks/maintenance.md` |
| A5 | Window runbook | `docs/runbooks/<app>-prep.md` |
| A6 | Window: redeploy `platform`, bootstrap, backup job | Dokploy, VPS, R2, GitHub Actions |

**A1 · Reserve the values.** Add a "Reserved for `<App>`" section to `operating-state.md` with:
- the app subnet: the next free `10.9x.0.0/24`, checked against the "Networks" table;
- the network `<app>-db-net`;
- the database and role `<app>`;
- the R2 prefix `postgres/<app>/`;
- the domain `<app>.marcosoria.dev`;
- the Entra tenant name.

Then add an `INF-D-NNN` entry for the reservation and one for the controlled restart of A6 to `decisions.md`.

**A2 · Database network.** In the `postgres` service, add the network `<app>-db` with the alias `pg`. Declare it at the
bottom with the fixed `name: "<app>-db-net"`. Check it with:
`docker compose --env-file platform/postgres/.env.example -f platform/postgres/docker-compose.yml config -q`.

**A3 · Role and database.** In `bootstrap.sql`, add:
- the required psql variable `<app>_password`, with its `Missing psql variable` guard;
- the role (`LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS`);
- the database `OWNER <app>`;
- `REVOKE CONNECT, TEMPORARY ... FROM PUBLIC` on the database;
- `REVOKE ALL ON SCHEMA public FROM PUBLIC` inside the database;
- extensions only if the app needs them, created by the superuser;
- the app in every summary query (roles, databases, CONNECT matrix, extensions).

In `v2-deploy.md`, "Bootstrap", add the password prompt and the `-v <app>_password=...` argument.

Test locally, in a stack named `infra-test-*`:
1. Run the bootstrap from `main`, then the new bootstrap twice. The second run prints the same summary.
2. The CONNECT matrix is `t` only on the diagonal.
3. A real login of each role into another database fails with `User does not have CONNECT privilege`.

**A4 · Backup freshness prefix.** Add `postgres/<app>/` to the default `-Prefix` of `backup-freshness.ps1`, before
`dokploy/`. Then update its Pester test (the number of prefixes) and the prefix list in `maintenance.md`. The new
prefix has no backup until A6, so the freshness check is off from just before the merge until the first backup.
See A6.

**A5 · Window runbook.** Copy `veritier-prep.md` to `<app>-prep.md` and change the names.

**A6 · Window.** Follow `<app>-prep.md`:
1. Set the repository variable `BACKUP_FRESHNESS_ENABLED=false`, then merge the PR that adds the prefix.
2. Run the pre-checks.
3. Redeploy `platform`. This is a controlled restart: the running apis reconnect.
4. Run the bootstrap with every app's password.
5. Add the backup job for database `<app>`, prefix `postgres/<app>/`, daily at 08:00 UTC, keep 8. Run it once.
6. Set `BACKUP_FRESHNESS_ENABLED=true` again, then run `backup-freshness` by hand: `PASS (n/n)`. If it fails, set
   the variable back to `false` and fix the cause.
7. Run the post-restart checklist.

## Part B · First deploy (once the app's images are in GHCR)
Run these steps in this order. Each one needs the step before it. Example:
[`veritier-first-deploy.md`](veritier-first-deploy.md).

| Step | What | Gate |
| --- | --- | --- |
| B1 | Compose file, `.env.example`, drift check (PR in this repo) | CI green: `compose-config`, `drift-check` |
| B2 | GHCR packages public | Anonymous pull works |
| B3 | DNS record | The name resolves |
| B4 | Dokploy Compose service | Environment set, domain attached |
| B5 | First deploy by hand, full SHA | `verify-release` 8/8, networks correct |
| B6 | CI deploys | `DEPLOY_ENABLED=true`, one manual run 8/8 |
| B7 | Monitoring and rollback drill | Monitor up, rollback 8/8 |
| B8 | Records | `operating-state.md`, `decisions.md` |

**B1 · Compose file.** Derive `apps/<app>/docker-compose.yml` from the app's generated
`deploy/compose/docker-compose.yaml` on its `main`, like `apps/finguard/` and `apps/vestalign/` (INF-D-005):
- services `api` and `web`, images `${API_IMAGE_REPO:?}:${IMAGE_TAG:?}` and `${WEB_IMAGE_REPO:?}:${IMAGE_TAG:?}`,
  `pull_policy: "always"`;
- `expose` only: no `ports`, no `container_name`;
- `mem_limit` api `512m`, web `64m`, `restart: "unless-stopped"`, logging driver `local`;
- network `app` with the reserved subnet, on both services, and the same subnet in the api's forwarded-headers known
  networks;
- network `db` (`name: "<app>-db-net"`, `external: true`) on the `api` only;
- `web` does not declare `dokploy-network`: the Domains tab adds it;
- every secret or id is `${VAR:?}`, with no defaults.

Then:
- Write `apps/<app>/.env.example` with placeholders only. The connection string uses host `pg`, database and role
  `<app>`, and `Timeout=5` (INF-D-006).
- Add the app to `$apps` and `$ignoredKeys` in `scripts/check-drift.ps1`.
- Add the app's folder to the `compose-config` loop in `.github/workflows/ci.yml`.
- Add the app to `README.md`.

Run `pwsh scripts/check-drift.ps1` locally. It must stay green.

**B2 · GHCR.** GitHub → Packages → `<app>-api`, `<app>-web` → Change visibility → **Public**. Check it with
`docker pull ghcr.io/marco-soria/<app>-web:<sha>` without `docker login`.

**B3 · DNS, before the domain is attached.** In Cloudflare, add an **A** record `<app>` to the public IP of
`ms-prod-1`: **DNS only (grey cloud), like the existing apps**, TTL Auto, no AAAA record. Do not proxy it, for two
reasons:
- Traefik issues the certificate itself with Let's Encrypt.
- nginx `real_ip` in each `web` trusts only `dokploy-network`. Through a Cloudflare proxy, every request would come
  from a Cloudflare address, which would hide the real client IP.

Check it with `Resolve-DnsName <app>.marcosoria.dev -Server 1.1.1.1`. Let's Encrypt in B4 needs the name to
resolve.

**B4 · Dokploy.**
1. Create the project `<app>`, then a **Compose** service.
2. Provider Git: repository `marcosoria-infra`, branch `main`, Compose Path `apps/<app>/docker-compose.yml`.
   Auto-deploy **off**, Isolated Deployments **off**.
3. Environment: copy `apps/<app>/.env.example` and fill in every value:
   - `IMAGE_TAG`: the **full SHA** of the latest green `images.yml` run on the app's `main`;
   - the connection string, with the `<app>` password from A6;
   - the `ENTRA_*` values of the app's tenant;
   - `TRUSTED_PROXY_CIDR`: the `dokploy-network` subnet.
4. **Domains**: host `<app>.marcosoria.dev`, service `web`, port `8080`, HTTPS with Let's Encrypt → Validate DNS.
5. Entra: add the SPA redirect URIs of the web app registration:
   - an app that uses the MSAL v5 redirect bridge: `https://<app>.marcosoria.dev/redirect.html` and
     `https://<app>.marcosoria.dev/`;
   - an app that does not: the origin, `https://<app>.marcosoria.dev`.

**B5 · First deploy by hand.** Click **Deploy**, then:
```powershell
pwsh scripts/verify-release.ps1 -Url https://<app>.marcosoria.dev -Sha <full sha> -WaitSeconds 300
```
Gate: `RESULT: PASS (8/8)`; keep the receipt. Then sign in. Run the networks loop of `v2-deploy.md`, B6 step 1:
- the `web` is on its app network and `dokploy-network`;
- the `api` is on its app network and `<app>-db-net` only;
- there are no port bindings anywhere.

**B6 · CI deploys** (INF-D-010 to INF-D-014; the app repo's `images.yml` has the same `deploy` job as the others).
1. Dokploy → Settings → API keys: create the key `gh-<app>`. Give it the same expiry as the other keys (see
   "Credentials with an expiry" in `operating-state.md`). Store it in the password manager.
2. Note the `composeId` of the app's Compose service (it is in the service URL).
3. In the app repo, Settings → Environments → **`production`**. Deployment branches and tags → **Selected
   branches** → `main` only. Then add, with the same names as the other apps:
   - secrets `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET` (the existing Tailscale OAuth client for `tag:ci`),
     `DOKPLOY_API_KEY` (`gh-<app>`) and `DOKPLOY_COMPOSE_ID`;
   - variables `DOKPLOY_HOST=ms-prod-1`, `APP_URL=https://<app>.marcosoria.dev` and `DEPLOY_ENABLED=false`.

   `DOKPLOY_COMPOSE_ID` is a **secret** for new apps, because GitHub prints variables in public logs (INF-D-036).
   FinGuard and VestAlign keep it as a variable.

   Use `gh secret set <NAME> --env production`, which prompts for the value.
4. Tailscale: no change. The existing policy already lets `tag:ci` reach `tag:prod:3000`.
5. Dokploy → the app → Environment: set `IMAGE_TAG=main` (INF-D-013). Do not deploy.
6. Set `DEPLOY_ENABLED=true`. Run `images.yml` by hand once, on `main` with `deploy: true`. Gate: the `deploy` job
   is green with `RESULT: PASS (8/8)`. If it fails, set `DEPLOY_ENABLED=false` again and fix the cause.

From then on, every merge to the app's `main` deploys.

**B7 · Monitoring and rollback drill.**
1. UptimeRobot: add an HTTPS monitor on `https://<app>.marcosoria.dev/health`, 5-minute interval, email alerts.
2. Rollback drill, as in `v3-ops.md` B4: set `IMAGE_TAG=<earlier full SHA>` → Deploy → `verify-release` 8/8 with
   that SHA. Then set `IMAGE_TAG=main` → Deploy → `verify-release` 8/8 with the current SHA. The existing rule
   applies: while `IMAGE_TAG` holds a SHA, a CI deploy redeploys that SHA and its verification fails. Set
   `DEPLOY_ENABLED=false` during the rollback, and set it back to `true` once `IMAGE_TAG=main` again.

**B8 · Records.**
1. In `operating-state.md`, move the app from "Reserved" to the "Services", "Networks", "Backups", "Monitoring" and
   "Credentials with an expiry" tables. Update the snapshot date.
2. In `maintenance.md`, add the app to the verify step and the memory limits.
3. In `decisions.md`, add an entry for the first deploy and the receipts.
