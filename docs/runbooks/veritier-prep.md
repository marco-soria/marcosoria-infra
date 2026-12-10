# VeriTier platform preparation — maintenance window on `ms-prod-1`

Owner-run, step by step, once, after the PR "reserve the shared platform for VeriTier" is merged. It is Part A of
[`add-app.md`](add-app.md) for VeriTier: it reserves the database, role, network and backup prefix. VeriTier itself is
**not deployed** (no app repository yet); Part B of `add-app.md` follows once its images are in GHCR.

Decisions: INF-D-027 (reservation), INF-D-028 (controlled restart of `postgres`). Reserved values:
[`operating-state.md`](../operating-state.md), "Reserved for VeriTier".

**What changes for the running apps.** Redeploying `platform` recreates the `postgres` container to attach
`veritier-db-net`. The FinGuard and VestAlign apis lose their database for the few seconds the restart takes. Their
connection pools reconnect without a redeploy. The data volume `pgdata` is not touched.

**Freshness check off during the change.** From the merge on, `backup-freshness` checks `postgres/veritier/`. Until
W3 writes the first object there, a run would report `MISSING` and fail. So set the repository variable
`BACKUP_FRESHNESS_ENABLED=false` **before** the merge (step P0). Set it back to `true` only in W3, after the first
`veritier` backup. Then run the workflow by hand at once: it must show `RESULT: PASS (4/4)`. The workflow checks
nothing while the variable is `false`, so the manual run needs it `true`. While it is `false`, the scheduled run
prints a notice and passes. Avoid the backup times, 08:00–08:45 UTC, for the window.

**Never paste a password, key, id or IP into a chat, issue, PR or screenshot.**

| Step | What | Gate |
| --- | --- | --- |
| P0 | Freshness check off, then merge | `BACKUP_FRESHNESS_ENABLED=false`; PR merged |
| P | Pre-checks | Both apps 8/8, fresh backups, baseline saved, `veritier` password stored |
| W1 | Redeploy `platform` (controlled restart) | `postgres` healthy on three db networks, no ports |
| W2 | Bootstrap with three passwords | CONNECT matrix diagonal only; rerun identical |
| W3 | Backup job for `veritier`, freshness check on | Object under `postgres/veritier/`; 4/4; `BACKUP_FRESHNESS_ENABLED=true` |
| C | Post-restart checklist | Both apps 8/8, every container up, memory normal |

## P0 · Freshness check off, then merge
1. In `marcosoria-infra`: `gh variable set BACKUP_FRESHNESS_ENABLED --body false`.
2. Merge the PR "reserve the shared platform for VeriTier".

Gate P0: `gh variable get BACKUP_FRESHNESS_ENABLED` prints `false`, and the PR is merged.

## P · Pre-checks
1. Note the full SHA each app serves (`https://<app>/version.json`) and check both:
   ```powershell
   pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <full sha>
   pwsh scripts/verify-release.ps1 -Url https://vestalign.marcosoria.dev -Sha <full sha>
   ```
   Both `RESULT: PASS (8/8)`. If one fails, stop: fix that first, not in this window.
2. Fresh backups: Dokploy → project `platform` → Compose `postgres` → **Backups** → run the `finguard` and the
   `vestalign` job by hand. R2 shows a new, non-empty object under each prefix.
3. Baseline on the VPS (`ssh prod`), kept in the terminal for step C:
   ```bash
   sudo docker ps --format '{{.Names}}  {{.Status}}' | sort
   free -h
   ```
4. The `finguard` and `vestalign` passwords are in the password manager. W2 sets them again, so they must be the
   current values. Generate the `veritier` password with `openssl rand -hex 32` and store it as a new entry.
5. Nobody else has a shell on the VPS (the bootstrap passwords show in the process list while it runs).

Gate P: both receipts 8/8, two fresh backups, baseline noted, three passwords in the password manager.

## W1 · Redeploy `platform` (controlled restart, INF-D-028)
1. Dokploy → project `platform` → Compose `postgres` → **Deploy** (it reads `platform/postgres/docker-compose.yml`
   from `main`).
2. On the VPS:
   ```bash
   PG=$(sudo docker ps -q --filter label=com.docker.compose.service=postgres --filter network=finguard-db-net)
   echo "$PG"   # exactly one id
   sudo docker inspect -f '{{.State.Health.Status}} | {{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}| ports: {{json .HostConfig.PortBindings}}' "$PG"
   sudo docker network inspect veritier-db-net -f '{{range .Containers}}{{.Name}} {{end}}'
   ```

Gate W1: `healthy | finguard-db-net veritier-db-net vestalign-db-net | ports: {}` (or `null`), and only the
`postgres` container is on `veritier-db-net`.

If `postgres` is not healthy after 2 minutes, stop the window. Run `sudo docker logs --tail 50 "$PG"` and report
the output. Do not run W2.

## W2 · Bootstrap
Follow [`v2-deploy.md`](v2-deploy.md), "Bootstrap", with the three passwords (the command prompts for `veritier` as
the third). Then run it a second time with the same passwords.

Gate W2 (both runs print the same summary; the second adds only the `vector` NOTICE):
- roles `finguard`, `veritier`, `vestalign`: `rolcanlogin` `t`, every other attribute `f`;
- databases `finguard`, `veritier`, `vestalign`: each owned by its role, `datacl` lists only the owner;
- CONNECT matrix: `t` only where the role and the database have the same name;
- extensions: `plpgsql` in `finguard` and `veritier`, `plpgsql, vector` in `vestalign`;
- `veritier`: `public_schema_acl` is `{pg_database_owner=UC/pg_database_owner}`.

If the bootstrap stops with an error, nothing after that line ran. Fix the cause, then rerun the whole script: it is
idempotent.

## W3 · Backup job, freshness check on
1. Dokploy → project `platform` → Compose `postgres` → **Backups** → add a job like the other two: superuser,
   database `veritier`, prefix `postgres/veritier/`, daily at 08:00 UTC, keep 8.
2. Run it once by hand. R2 shows one non-empty object under `postgres/veritier/`.
3. Turn the check back on: `gh variable set BACKUP_FRESHNESS_ENABLED --body true`.
4. `marcosoria-infra` → Actions → `backup-freshness` → **Run workflow**. If the result is not `RESULT: PASS (4/4)`,
   set the variable back to `false` and fix the cause.

Gate W3: `RESULT: PASS (4/4)` and `BACKUP_FRESHNESS_ENABLED=true`.

## C · Post-restart checklist
1. Both apps again, with the SHAs from P1: `verify-release` → `RESULT: PASS (8/8)` for each. Then sign in to each
   app and open one page that reads data. If an api's `/health` fails for more than 2 minutes, redeploy that app
   in Dokploy (`IMAGE_TAG` unchanged) and check again.
2. `sudo docker ps --format '{{.Names}}  {{.Status}}' | sort`: every container of the P3 baseline is `Up`, and none
   is restarting. Only the `postgres` uptime is new.
3. The networks loop of [`v2-deploy.md`](v2-deploy.md), B6 step 1. Each api is still on its app network and its own
   `<app>-db-net` only. `postgres` is now on the three db networks. There are no port bindings.
4. `free -h` and `sudo docker stats --no-stream`: memory close to the baseline, `postgres` well under 1 GiB.
5. UptimeRobot: both monitors up. A short DOWN/UP pair during W1 is possible and expected.

## Report back
Gates P, W1–W3 and C (OK / failed), the two `verify-release` receipts from C, the `backup-freshness` receipt, and any
difference from this runbook. The next session moves VeriTier from "reserved" to "platform ready" in
[`operating-state.md`](../operating-state.md) (snapshot date, backups 4/4).
