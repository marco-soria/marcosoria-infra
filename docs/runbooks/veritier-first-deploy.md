# VeriTier first deploy on `ms-prod-1`

Owner-run, step by step, once. It is Part B of [`add-app.md`](add-app.md) with VeriTier's values. The platform side
(database, role, network, backup job) has been ready since 2026-12-10 (INF-D-029).

First release: `c366670a879845f91206d6e42c4bfa8f459d0d20`.

**Never paste a password, key, id or IP into a chat, issue, PR or screenshot.** Avoid 08:00–08:45 UTC (backups).

| Step | What | Gate |
| --- | --- | --- |
| V0 | Values at hand | Six values in the password manager |
| V1 | Images public | Both pulls work without a login |
| V2 | Merge the PR that adds `apps/veritier/` | CI green |
| V3 | DNS record | The name resolves |
| V4 | Dokploy service | Environment and domain set, not deployed yet |
| V5 | First deploy by hand | `verify-release` 8/8, sign-in, networks, visitor address |
| V6 | CI deploys | One manual run 8/8 |
| V7 | Monitor | DOWN and UP emails received |
| V8 | Backup and restore drill | `RESULT: MATCH`, freshness 4/4 |
| V9 | Records, first automatic deploy, rollback | Two PRs merged, rollback 8/8 both ways |

## V0 · Values
From the password manager or the Entra admin center: the `veritier` database password, the tenant id, the tenant
subdomain (`veritierid`), the client ids of "VeriTier API" and "VeriTier Web", and Dokploy's admin login.

In Entra, "VeriTier Web" → Authentication has `https://veritier.marcosoria.dev/redirect.html` and
`https://veritier.marcosoria.dev/` as single-page application URIs.

## V1 · Images
GitHub → Packages → `veritier-api` and `veritier-web` → Package settings → Change visibility → **Public**. Then:
```powershell
$sha = "c366670a879845f91206d6e42c4bfa8f459d0d20"
docker logout ghcr.io
docker pull ghcr.io/marco-soria/veritier-api:$sha
docker pull ghcr.io/marco-soria/veritier-web:$sha
```

## V2 · Merge
Merge the PR that adds `apps/veritier/`. Dokploy reads that file from `main`.

## V3 · DNS
Cloudflare: an **A** record `veritier` to the public IP of `ms-prod-1`, **DNS only (grey cloud)**, TTL Auto, no AAAA.
```powershell
Resolve-DnsName veritier.marcosoria.dev -Server 1.1.1.1
```
Do not continue until it resolves: Let's Encrypt needs it.

## V4 · Dokploy
1. Create the project `veritier`, then a **Compose** service.
2. Provider Git: repository `marcosoria-infra`, branch `main`, Compose Path `apps/veritier/docker-compose.yml`.
   Auto-deploy **off**, Isolated Deployments **off**.
3. Environment: copy [`apps/veritier/.env.example`](../../apps/veritier/.env.example) and replace the placeholders.
   For this first deploy `IMAGE_TAG` is the **full SHA** above, not `main`.
4. Domains: host `veritier.marcosoria.dev`, service `web`, port `8080`, HTTPS with Let's Encrypt → Validate DNS.

## V5 · First deploy
1. Click **Deploy**. Then, from an up-to-date checkout of this repository:
   ```powershell
   $sha = "c366670a879845f91206d6e42c4bfa8f459d0d20"
   pwsh scripts/verify-release.ps1 -Url https://veritier.marcosoria.dev -Sha $sha -WaitSeconds 300
   ```
   Gate: `RESULT: PASS (8/8)`. The api's first start logs one harmless error about the missing migrations history table.
2. **Sign-in**, each account in its own private window: Analyst, Reviewer, Admin and a guest see their access; a reload
   keeps the session; sign out works.
3. **Networks**, on the VPS (`ssh prod`):
   ```bash
   for s in web api postgres; do
     for c in $(sudo docker ps -q --filter "label=com.docker.compose.service=$s"); do
       sudo docker inspect -f '{{.Name}}: {{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}| ports: {{json .HostConfig.PortBindings}}' "$c"
     done
   done
   ```
   VeriTier's `web` is on its app network and `dokploy-network`. Its `api` is on its app network and `veritier-db-net`
   only. No port bindings anywhere.
4. **Visitor address.** Wait one minute, then from the PC:
   ```powershell
   1..25 | ForEach-Object { (Invoke-WebRequest https://veritier.marcosoria.dev/api/v1/version -SkipHttpErrorCheck).StatusCode } | Group-Object -NoElement
   ```
   About 20 answers are 200 and the rest 429. In the same minute, a phone on **mobile data** opens the same address and
   gets the SHA. If the phone gets 429 too, `TRUSTED_PROXY_CIDR` is wrong.
5. **Memory**: `sudo docker stats --no-stream`. Note VeriTier's `api` and `web`.
6. FinGuard and VestAlign still answer: open `/health` of each.

## V6 · CI deploys
1. Dokploy → Settings → API keys: create `gh-veritier`, expiry **2027-12-09** like the others. Store it in the password
   manager. Note the `composeId` in the URL of the VeriTier service.
2. GitHub, `marco-soria/veritier` → Settings → Environments → `production` (create it if it is missing) → Deployment
   branches and tags → **Selected branches** → `main`.
3. Secrets; each command prompts for the value:
   ```powershell
   $repo = "marco-soria/veritier"
   gh secret set TS_OAUTH_CLIENT_ID --env production --repo $repo
   gh secret set TS_OAUTH_SECRET --env production --repo $repo
   gh secret set DOKPLOY_API_KEY --env production --repo $repo
   gh secret set DOKPLOY_COMPOSE_ID --env production --repo $repo
   gh variable set DOKPLOY_HOST --env production --repo $repo --body ms-prod-1
   gh variable set APP_URL --env production --repo $repo --body https://veritier.marcosoria.dev
   gh variable set DEPLOY_ENABLED --env production --repo $repo --body false
   ```
   The Tailscale values are the existing OAuth client for `tag:ci`.
4. Dokploy → VeriTier → Environment: `IMAGE_TAG=main`. Save, do not deploy.
5. Turn it on and run it once by hand:
   ```powershell
   gh variable set DEPLOY_ENABLED --env production --repo $repo --body true
   gh workflow run images.yml --repo $repo --ref main -f deploy=true
   ```
   Gate: the `deploy` job is green and its summary shows `RESULT: PASS (8/8)`. If it fails, set `DEPLOY_ENABLED` to
   `false` first, then look for the cause.

From here on, every merge to VeriTier's `main` deploys.

## V7 · Monitor
1. UptimeRobot: HTTPS monitor on `https://veritier.marcosoria.dev/health`, 5-minute interval, email alerts.
2. Once it is up, stop only VeriTier's `web` until the DOWN email arrives (5–10 minutes), then start it:
   ```bash
   sudo docker ps --filter label=com.docker.compose.service=web --format '{{.Names}}'   # pick VeriTier's
   sudo docker stop <veritier web container>
   sudo docker start <veritier web container>
   ```
   Gate: DOWN and UP emails received. Note both times (UTC).

## V8 · Backup and restore drill
Follow [`restore-drill.md`](restore-drill.md) with `DB=veritier`, with no deploy in between. The database holds only the
migrations history now, so expect `RESULT: MATCH (1 tables, 1 rows, …)`. This proves the path; repeat the drill when
VeriTier holds customer files.

Then `marcosoria-infra` → Actions → `backup-freshness` → Run workflow: `RESULT: PASS (4/4)`.

## V9 · Records, first automatic deploy and rollback
1. Report back (below). It feeds a records PR in this repository and a status PR in `veritier`.
2. Merge the `veritier` PR. CI, `images` and `deploy` run by themselves. Gate: `RESULT: PASS (8/8)` with the new SHA.
3. Rollback drill, now that two releases exist:
   ```powershell
   gh variable set DEPLOY_ENABLED --env production --repo marco-soria/veritier --body false
   ```
   Dokploy: `IMAGE_TAG=c366670a879845f91206d6e42c4bfa8f459d0d20` → Deploy → `verify-release` with that SHA, 8/8.
   Then `IMAGE_TAG=main` → Deploy → `verify-release` with the current SHA, 8/8. Set `DEPLOY_ENABLED` back to `true`.

## If something fails
| Symptom | Look at |
| --- | --- |
| Dokploy cannot pull the image | V1: a package is still private, or `IMAGE_TAG` is not the full SHA |
| The certificate check fails | V3: the record is proxied, has an AAAA, or did not resolve before the domain was added |
| 502 on `/health` | `sudo docker logs --tail 50 <veritier api container>`: connection string, password or `veritier-db-net` |
| `web` restarts | Its log names the variable with a bad format, never the value |
| 503 on `/health` | The api runs but cannot reach PostgreSQL |
| AADSTS50011 at sign-in | V0: the two production URIs in Entra, exact path and slash |
| 401 after sign-in | `ENTRA_API_CLIENT_ID`, or the api app does not issue v2 tokens |

To take VeriTier down: Dokploy → the service → Stop. FinGuard, VestAlign and `postgres` are not touched.

## Report back
Gates V1–V8 (OK or failed), the `verify-release` receipts, memory of `api` and `web`, the DOWN and UP times, and the
restore drill's object key, size and `RESULT:` line. No ids, IPs or emails.
