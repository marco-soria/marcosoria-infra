# V3 operations runbook — CI deploys, backups, restore drill and monitoring on `ms-prod-1`

Owner-run, step by step. Source: brief `brief-v3-ci-deploy-backups-monitoring.md`, Part B. Decisions INF-D-010 to
INF-D-020.

**Order:** B1–B3 first (the credentials exist before any workflow uses them), then merge A1 (this repository), A2
(`finguard`) and A3 (`vestalign`), then B4–B8.

**Never paste a secret, key, token, id or IP into a chat, issue, PR or screenshot.** Store each one in the password
manager first and set it from there (`gh secret set … ` reads it from the prompt, not from the shell history).

| Step | What | Gate |
| --- | --- | --- |
| B1 | Tailscale policy, `tag:prod`, OAuth client | Policy tests pass; `ssh prod` still works |
| B2 | Dokploy API keys, compose ids, `IMAGE_TAG=main` | Two keys with expiry; ids noted |
| B3 | GitHub environment `production` in both app repos | Secrets and variables set, `DEPLOY_ENABLED=false` |
| B4 | Merge A1/A2/A3, enable deploys, test a rollback | Two green `deploy` jobs with receipts |
| B5 | Cloudflare R2 bucket and tokens | Two tokens stored, bucket lock active |
| B6 | Dokploy backups, `backup-freshness` | Three non-empty objects; `backup-freshness` green |
| B7 | Restore drill (one database) | Receipt with UTC time, object key and counts |
| B8 | UptimeRobot, monthly maintenance, R-74 | DOWN and UP alerts received; upload time noted |

## B1 · Tailscale
Do these in this order. A wrong policy or tag can lock you out of the VPS.
1. Admin console → **Access controls**: paste [`tailscale/policy.hujson`](../../tailscale/policy.hujson) (from `main`
   after the A1 merge, or the PR draft), **replacing** the default allow-all. Run its **tests** and save only if they
   pass.
2. **Machines** → `ms-prod-1` → Edit ACL tags → add `tag:prod`.
3. Open a **new** terminal and run `ssh prod`. Close the old session only after the new one works. If it fails, keep
   the old session open, remove `tag:prod` in the console (or restore the previous policy from the Access controls
   history) and try again.
4. **Settings → OAuth clients** → Generate: scope **Auth Keys (write)**, tag `tag:ci`. Store the client ID and secret
   in the password manager.

Gate B1: the policy tests pass (`tag:ci` reaches `tag:prod:3000`, not `tag:prod:22` nor `tag:prod:5432`) and `ssh prod`
works from a new terminal.

## B2 · Dokploy
1. **Settings → API keys**: create **two** keys, `gh-finguard` and `gh-vestalign`, each with an expiry (for example
   6 months). Put the expiry date in your calendar. Store both keys.
2. Note the `composeId` of the FinGuard and VestAlign Compose services (it is in the service URL).
3. In each app's service → Environment: set `IMAGE_TAG=main`. **Do not redeploy yet.**

Gate B2: two keys with expiry stored; both compose ids noted.

## B3 · GitHub (in `finguard` and in `vestalign`)
Settings → Environments → **`production`**:
- Secrets: `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`, `DOKPLOY_API_KEY` (that app's key).
- Variables: `DOKPLOY_HOST=ms-prod-1`, `DOKPLOY_COMPOSE_ID`, `APP_URL` (`https://finguard.marcosoria.dev` /
  `https://vestalign.marcosoria.dev`), `DEPLOY_ENABLED=false` for now.

From a terminal, in each repository: `gh secret set TS_OAUTH_SECRET --env production` (it prompts for the value), and
`gh variable set DEPLOY_ENABLED --env production --body false`.

Gate B3: both repos show the three secrets and four variables in `production`.

## B4 · Merge and enable CI deploys
1. Merge A1, A2 and A3.
2. In both app repos set `DEPLOY_ENABLED=true` (environment `production`).
3. Push a small commit to each app's `main` (for example a docs change). `images.yml` runs, then its `deploy` job.

Gate B4: each `deploy` job is green, its summary holds the `verify-release` receipt with `RESULT: PASS (8/8)`, and
`https://<app>/version.json` shows the new SHA.

**Test rollback (one app):**
1. Dokploy → the app → Environment: `IMAGE_TAG=<full SHA of the previous release>` → **Deploy**.
2. `pwsh scripts/verify-release.ps1 -Url https://<app> -Sha <that SHA> -WaitSeconds 300` → `RESULT: PASS (8/8)`.
3. Set `IMAGE_TAG=main` again → **Deploy** → `verify-release` with the current `main` SHA.

## B5 · Cloudflare R2
1. R2 → Create bucket `ms-prod-backups`: private, Standard storage class.
2. Manage API tokens → token **Object Read & Write**, bucket `ms-prod-backups` only, with an expiry (for Dokploy).
3. Another token **Object Read** only, same bucket, with an expiry (for GitHub, `backup-freshness`).
4. Bucket → Settings → **Bucket lock**: a rule with no prefix, retention **7 days**.
5. Note the S3 endpoint of your account (`https://<account id>.r2.cloudflarestorage.com`).

Gate B5: both tokens stored with their expiry in the calendar; the lock rule is active.

## B6 · Backups in Dokploy and the freshness check
1. Dokploy → Settings → **S3 Destinations** → add R2: access key and secret of the **Read & Write** token, bucket
   `ms-prod-backups`, region `auto`, endpoint from B5 → **Test** → save.
2. Project `platform` → Compose `postgres` → **Backups**: two jobs, both with the superuser, daily at 08:00 UTC, keep 8:
   - database `finguard`, prefix `postgres/finguard/`
   - database `vestalign`, prefix `postgres/vestalign/`
3. Settings → **Web Server** → Backups: daily at 08:30 UTC, prefix `dokploy/`, **Include encryption key** on.
4. Run each of the three backups once by hand.
5. In `marcosoria-infra` → Settings → Secrets and variables → Actions (repository level):
   secrets `R2_RO_ACCESS_KEY_ID`, `R2_RO_SECRET_ACCESS_KEY` (the **Read** token); variable `R2_ENDPOINT`.
6. Set the repository variable `BACKUP_FRESHNESS_ENABLED=true`. Then Actions → `backup-freshness` → Run workflow.

Until step 6 the scheduled run prints a notice and passes. After it, missing secrets or a stale backup fail the run
and GitHub emails you.

Gate B6: three non-empty objects in R2 (one per prefix) and a green `backup-freshness` run with `RESULT: PASS (3/3)`.

## B7 · Restore drill
Follow [`restore-drill.md`](restore-drill.md) for one database (for example `finguard`).

Gate B7: the receipt (UTC time, object key, counts before and after) is saved and the drill log row is added.

## B8 · Monitoring and maintenance
1. UptimeRobot (free): two **HTTPS** monitors, `https://finguard.marcosoria.dev/health` and
   `https://vestalign.marcosoria.dev/health`, 5-minute interval, email alerts.
2. Test one alert: pause the app's `web` in Dokploy (or point a temporary monitor at a wrong path) until the DOWN
   email arrives, then restore it and wait for the UP email. Run `verify-release` afterwards.
3. Put the monthly maintenance ([`maintenance.md`](maintenance.md)) in your calendar.
4. **R-74:** in VestAlign, upload a ~9 MB prospectus (under the limit) and note how long it takes. Report it if it
   takes more than ~40 s.

Gate B8: DOWN and UP emails received; maintenance scheduled; upload time noted.

## Report back
Gates B1–B8, both CI deploy receipts, the restore receipt and the 9 MB upload time.
