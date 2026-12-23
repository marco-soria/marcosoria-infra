# AGENTS.md — marcosoria-infra

Shared instructions for every AI coding agent working in this repo (Claude Code, Cursor).
Keep this file short. Anything that can be enforced is enforced by CI, not by this file.

## What this repository is
The shared platform of the VPS `ms-prod-1` for FinGuard, VestAlign and VeriTier: the PostgreSQL service, the database
bootstrap and the Compose files that Dokploy runs for each app, plus release verification and drift checks. It is
**public**: it never holds secrets, IP addresses, tenant ids or client ids. Contract: `docs/app-platform-contract.md`.

## Layout
```
platform/postgres/    shared PostgreSQL 18 (pgvector) Compose service and the owner-run bootstrap.sql
apps/<app>/           the VPS Compose file of each app and its .env.example (placeholders only)
tailscale/            policy.hujson, the tailnet ACL as documentation-as-code (pasted by the owner)
scripts/              verify-release.ps1 (read-only release check), check-drift.ps1 (compose drift vs. the apps),
                      backup-freshness.ps1 (read-only R2 backup age check), restore-drill.sh (owner-run on the VPS)
scripts/tests/        bash fixture test of restore-drill.sh (Docker)
tests/                Pester tests of the scripts
docs/runbooks/        owner runbooks (deploy, bootstrap)
docs/decisions.md     decision log, IDs INF-D-NNN, append-only (CI-enforced)
docs/briefs/          briefs that drive each session
```

## Rules
- Agents write files only. Never SSH, never call Dokploy, Cloudflare, Entra or GitHub settings, never push. The owner
  pushes and opens the PR with the commands from the Close-out block.
- No secrets, IPs or ids in committed files. `.env.example` files hold placeholders only; real values live in Dokploy.
- Every secret or id in a Compose file is `${VAR:?}` (no defaults). No `ports` and no `container_name` in VPS files.
- Images: app images run the moving `main` tag in Dokploy; rollback and pinning by full SHA (INF-D-013). Platform
  images are pinned by digest.
- The app Compose files are derived from each app's generated `deploy/compose/docker-compose.yaml`; never edit those
  in the app repos from here. `scripts/check-drift.ps1` must stay green.
- `docs/decisions.md` is append-only: add a new entry that supersedes an old one instead of editing it.

## Commands
- Validate a Compose file: `docker compose --env-file apps/finguard/.env.example -f apps/finguard/docker-compose.yml config -q`
- Drift check: `pwsh scripts/check-drift.ps1`
- Tests: `pwsh -c "Invoke-Pester tests"`; analyzer: `pwsh -c "Invoke-ScriptAnalyzer -Path scripts,tests -Recurse"`
- Restore drill test (Docker): `bash scripts/tests/restore-drill.test.sh`; shellcheck runs in the CI job `restore-drill`
- Release check (read-only): `pwsh scripts/verify-release.ps1 -Url https://<host> -Sha <40 hex>`

## Closing a work session
1. **Baseline first.** Before starting containers, list the running ones (`docker ps`). Never stop or remove anything
   from that baseline.
2. **Local stacks** use Compose project names starting with `infra-test-`; port overrides stay outside the repo.
3. **Close what you open.** Before the final message run `docker compose -p <project> down -v` for every
   `infra-test-*` project you started. Never remove volumes you did not create.
4. **Close-out block** at the end of the final message: what was stopped, "Still running: none" (or what and why),
   "local stacks down: yes/no", `git log --oneline main..HEAD`, `git diff --stat main...HEAD`, the PR body path
   (`.git/pr-body.md`), and the owner's commands (`git push -u origin <branch>`,
   `gh pr create --base main --head <branch> --title "<title>" --body-file .git/pr-body.md`, after merge
   `git switch main; git pull --ff-only; git branch -d <branch>`).

## Conventions
- Everything in the repo is written in English.
- Conventional Commits. Branch per brief, PR to `main`, squash merge, never commit to `main`.
- GitHub Actions are pinned by full commit SHA with the version in a comment; Dependabot updates them.

## When unsure
Read `docs/decisions.md` and `docs/app-platform-contract.md` first. If a task contradicts them, stop and ask.
