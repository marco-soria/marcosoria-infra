# Monthly maintenance — `ms-prod-1` (INF-D-018)

Owner-run, once a month (calendar reminder), about 20 minutes. Note the date and anything unusual at the end of the
month's checklist in your private notes.

1. **Backups fresh.** GitHub → `marcosoria-infra` → Actions → `backup-freshness`: the last runs are green. In R2,
   each prefix (`postgres/finguard/`, `postgres/vestalign/`, `postgres/veritier/`, `dokploy/`) holds up to 8 daily objects, none empty.
   Check token expiry dates (R2 tokens, Dokploy API keys `gh-finguard` / `gh-vestalign` / `gh-veritier`): renew
   any that expire within a month.
2. **Disk and RAM.** On the VPS:
   ```bash
   df -h /
   free -h
   sudo docker stats --no-stream
   sudo docker system df
   ```
   Disk under 80 %. Memory against the limits: postgres 1 GiB, FinGuard api 768 MiB (INF-D-019), VestAlign and
   VeriTier api 512 MiB, each web 64 MiB. An api steadily above ~80 % of its limit at rest: report it.
   Unused images pile up with `IMAGE_TAG=main`: `sudo docker image prune -a --filter until=720h` if the disk grows.
3. **`apt` updates.**
   ```bash
   sudo apt update && apt list --upgradable
   sudo apt upgrade
   ```
4. **Reboot check.** If `/var/run/reboot-required` exists, reboot in a quiet moment (`sudo reboot`), then check that
   `ssh prod` works and every container is back (`sudo docker ps`).
5. **Dokploy release notes before upgrades.** Read the release notes of every version between the current one and
   the target before upgrading. After an upgrade, compare `traefik.yml` with [`traefik.md`](traefik.md).
6. **Verify the three apps.** From your PC, with the SHA each app serves on `main`:
   ```powershell
   pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <full sha>
   pwsh scripts/verify-release.ps1 -Url https://vestalign.marcosoria.dev -Sha <full sha>
   pwsh scripts/verify-release.ps1 -Url https://veritier.marcosoria.dev -Sha <full sha>
   ```
   Each `RESULT: PASS (8/8)`. UptimeRobot shows the three monitors up.
7. **Update [`docs/operating-state.md`](../operating-state.md)** (date, versions, memory, open items).
