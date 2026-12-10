# V2 deployment runbook — shared PostgreSQL, FinGuard and VestAlign on `ms-prod-1`

Owner-run, step by step, after the V2 PR is merged. Deploys are manual (Dokploy "Deploy" button) with immutable
full-SHA image tags; V3 automates them. **There are no backups until V3: demo data only** (R-75).

Keep an SSH session (`ssh prod`) open. Generate every password with `openssl rand -hex 32` (hex only, so it is safe
inside a connection string) and store it in the password manager before using it.

| Step | What | Gate |
| --- | --- | --- |
| B0 | GHCR packages public | Anonymous pull works |
| B1 | Dokploy project `platform`: PostgreSQL | `postgres` healthy, no published ports |
| B2 | Bootstrap (once) | Roles, databases, `vector` only in `vestalign`; a rerun changes nothing |
| B3 | DNS | Both names resolve to the VPS |
| B4 | FinGuard | `verify-release.ps1` all PASS, sign-in and upload work |
| B5 | VestAlign | `verify-release.ps1` all PASS, its VPS smoke V1–V8 |
| B6 | Platform checks | Networks, real client IP, 11 MB upload, memory |

## B0 · Public packages
GitHub → profile → Packages → `finguard-api`, `finguard-web`, `vestalign-api`, `vestalign-web` → Package settings →
Change visibility → **Public** (D-473). Check from any machine: `docker pull ghcr.io/marco-soria/finguard-web:<sha>`
without `docker login`.

## B1 · PostgreSQL (Dokploy project `platform`)
1. Create Project `platform` → Create Service → **Compose**.
2. Provider **Git**: repository `marcosoria-infra`, branch `main`, Compose Path `platform/postgres/docker-compose.yml`.
   Auto-deploy **off**, Isolated Deployments **off**.
3. Environment: `POSTGRES_PASSWORD=<new password>` (see `platform/postgres/.env.example`).
4. **Deploy**.

Gate B1:
```bash
sudo docker ps --filter label=com.docker.compose.service=postgres --format '{{.Names}}  {{.Status}}  ports=[{{.Ports}}]'
```
Status shows `(healthy)` and `ports=[]` is empty (5432 is not published).

## Bootstrap
B2 runs [`platform/postgres/bootstrap.sql`](../../platform/postgres/bootstrap.sql) **once**, as the superuser,
inside the container. It creates the login roles `finguard`, `vestalign` and `veritier` (never superusers), their
databases, revokes `CONNECT` from `PUBLIC`, creates `vector` in `vestalign` only (VA-AR-003) and revokes schema
`public` from `PUBLIC` in `veritier` (INF-D-027). Since INF-D-027 every run needs all three passwords.

Before you run it:
- The three `-v` values are **visible in the host process list** (`ps`) while the command runs. This is accepted on
  this single-admin host; do not run it while anyone else has a shell there.
- **Never paste the passwords** (or the terminal showing them) into chats, issues or screenshots.
- **Rerun only with the same passwords from the password manager.** The script runs `ALTER ROLE ... PASSWORD` every
  time, so a rerun with other values resets the passwords and the apps stop connecting until their connection
  strings are updated.

```bash
# 1. Get the script from main and read it before running it.
curl -fsSL https://raw.githubusercontent.com/marco-soria/marcosoria-infra/main/platform/postgres/bootstrap.sql -o /tmp/bootstrap.sql
less /tmp/bootstrap.sql

# 2. The PostgreSQL container of the platform project (the only container on finguard-db-net with that service name).
PG=$(sudo docker ps -q --filter label=com.docker.compose.service=postgres --filter network=finguard-db-net)
echo "$PG"   # exactly one id

# 3. The three app passwords from the password manager (typed, not echoed, not in shell history).
read -rsp 'finguard password: ' FG_PW; echo
read -rsp 'vestalign password: ' VA_PW; echo
read -rsp 'veritier password: ' VT_PW; echo

# 4. Run it, then forget the passwords.
sudo docker exec -i "$PG" psql -X -q -U postgres -d postgres \
  -v finguard_password="$FG_PW" -v vestalign_password="$VA_PW" -v veritier_password="$VT_PW" \
  -f - < /tmp/bootstrap.sql
unset FG_PW VA_PW VT_PW
rm /tmp/bootstrap.sql
```

Gate B2: the summary at the end shows the three roles with `rolcanlogin = t` and every other attribute `f`, each
database owned by its role with `datacl` listing only the owner, a CONNECT matrix that is `t` only on the diagonal
(each role on its own database), extensions `plpgsql` in `finguard` and `veritier` and `plpgsql, vector` in
`vestalign`, and `public_schema_acl` `{pg_database_owner=UC/pg_database_owner}` in `veritier`.
A second run (same passwords) prints the same summary plus `NOTICE: extension "vector" already exists, skipping`.
A run without the `-v` values stops with `Missing psql variable ...` and changes nothing.

## B3 · DNS (Cloudflare)
Two **A** records to the public IP of `ms-prod-1`, **DNS only** (grey cloud), TTL Auto: `finguard`, `vestalign`.
No AAAA records. Check: `Resolve-DnsName finguard.marcosoria.dev -Server 1.1.1.1` (and `vestalign`).

## B4 · FinGuard (Dokploy project `finguard`)
1. Compose → Git, `marcosoria-infra`, `main`, Compose Path `apps/finguard/docker-compose.yml`, auto-deploy off,
   Isolated Deployments off.
2. Environment: copy [`apps/finguard/.env.example`](../../apps/finguard/.env.example) and fill in:
   - `IMAGE_TAG`: the full SHA of the latest green `images.yml` run on FinGuard's `main`.
   - `FINGUARD_DB_CONNECTION_STRING=Host=pg;Port=5432;Database=finguard;Username=finguard;Password=<finguard password>;Timeout=5`
   - `ENTRA_*`: tenant `finguardid` (Entra admin center).
   - `TRUSTED_PROXY_CIDR=10.0.1.0/24` (the `dokploy-network` subnet, D-496).
3. **Domains**: host `finguard.marcosoria.dev`, service `web`, port `8080`, HTTPS with Let's Encrypt → Validate DNS.
4. **Deploy**.
5. Entra: in the `FinGuard Web` app registration, `https://finguard.marcosoria.dev` is still an SPA redirect URI.

Gate B4:
```powershell
pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <full sha>
```
Every line is `PASS` and the last one is `RESULT: PASS (8/8)`; keep the receipt. Then sign in, upload
`samples/demo/03-breached.csv` (FinGuard repository) and see the context "Written offline by an AI model … and
reviewed".

## B5 · VestAlign (Dokploy project `vestalign`)
Same as B4 with `apps/vestalign/docker-compose.yml`, database and role `vestalign`, tenant `vestalignid`, host
`vestalign.marcosoria.dev`. Before deploying: in Entra (`vestalignid`, web app registration) add
`https://vestalign.marcosoria.dev` as an SPA redirect URI and set `ENTRA_REDIRECT_URI` to that value.

Gate B5: `verify-release.ps1` all PASS for `https://vestalign.marcosoria.dev` and VestAlign's VPS smoke V1–V8
(`docs/testing/manual-smoke.md` in the VestAlign repository).

## B6 · Platform checks
1. **Networks** (Domains tab must have added `dokploy-network` to each `web`):
   ```bash
   for s in web api postgres; do
     for c in $(sudo docker ps -q --filter "label=com.docker.compose.service=$s"); do
       sudo docker inspect -f '{{.Name}}: {{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}| ports: {{json .HostConfig.PortBindings}}' "$c"
     done
   done
   ```
   Expected: each `web` on its app network **and** `dokploy-network`; each `api` on its app network and its
   `<app>-db-net` only; `postgres` on `finguard-db-net` and `vestalign-db-net` only; no port bindings anywhere.
2. **Real client IP (R-69)**: from your PC, 21 quick requests to `https://finguard.marcosoria.dev/api/v1/version`
   end in `429`; at the same time a phone on mobile data gets `200` from the same URL.
3. **11 MB upload (R-74)**: in VestAlign, the ~10 MB prospectus upload as admin finishes without error.
4. **Memory**: `free -h` and `sudo docker stats --no-stream`. Limits: postgres 1 GiB, each api 512 MiB, each web
   64 MiB (D-500).

## Report back
Gates B1–B6 (OK / failed), both `verify-release` receipts, the B6 output (short), and any difference from this
runbook. That feeds V3: deploys from CI over Tailscale, backups to R2 with a tested restore, external monitoring.
