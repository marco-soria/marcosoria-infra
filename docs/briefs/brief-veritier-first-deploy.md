# Brief: VeriTier Compose file for its first deploy

Branch `feat/veritier-compose`. PR title: "feat: add VeriTier's Compose file and first-deploy runbook".
Decisions: INF-D-035, INF-D-036.

## Goal
Everything in this repository that VeriTier's first deploy needs (`add-app.md`, step B1). The owner then follows
`docs/runbooks/veritier-first-deploy.md`, which is already written and is committed with this brief.

## Context
- VeriTier's `main` is `c366670a879845f91206d6e42c4bfa8f459d0d20`. Its generated Compose file is
  `deploy/compose/docker-compose.yaml` in `marco-soria/veritier` (public). It meets contract rows 1–16.
- `apps/vestalign/` is the closest existing example.

## Rules
Those of `AGENTS.md`. Files only: never call the VPS, Dokploy, Cloudflare, Entra or GitHub settings, and never push.
No ids, IPs or secrets. Present a plan and wait for approval.

## Tasks
1. `apps/veritier/docker-compose.yml`, derived from the generated file. Differences from `apps/vestalign/`:
   - api environment: the seven keys of the generated file. **No `ASPNETCORE_FORWARDEDHEADERS_ENABLED`**: VeriTier's
     api sets its trusted proxies itself (its ADR-0006).
   - connection string `ConnectionStrings__veritier` from `${VERITIER_DB_CONNECTION_STRING:?}`;
   - `ForwardedHeaders__KnownNetworks` and the `app` subnet are `10.91.0.0/24`; `db` is `veritier-db-net`, external;
   - web environment: `ENTRA_CLIENT_ID`, `ENTRA_AUTHORITY`, `ENTRA_API_SCOPE`, `TRUSTED_PROXY_CIDR`. No `AUTH_MODE` and
     no `ENTRA_REDIRECT_URI`;
   - `mem_limit` api `512m`, web `64m`. Same images, `pull_policy`, `expose`, `restart` and logging as the others.
2. `apps/veritier/.env.example`: placeholders only, in the style of the others: host `pg`, database and role `veritier`,
   `Timeout=5`, tenant `veritierid`, `IMAGE_TAG=main` with the note about the full SHA for the first deploy.
3. `scripts/check-drift.ps1`: add VeriTier to `$apps` and `$ignoredKeys` (nothing ignored).
4. `.github/workflows/ci.yml`: add `apps/veritier` to the `compose-config` loop.
5. `docs/runbooks/add-app.md`, for this and later apps:
   - B4 step 5: an app that uses the MSAL v5 redirect bridge registers `https://<app>.marcosoria.dev/redirect.html` and
     `https://<app>.marcosoria.dev/`; one that does not registers the origin.
   - B6 step 3: `DOKPLOY_COMPOSE_ID` is a **secret** for new apps, because GitHub prints variables in public logs. FinGuard
     and VestAlign keep it as a variable. The `production` environment accepts deployments from `main` only.
   - Add `veritier-first-deploy.md` as the example of Part B.
6. `README.md`: a row for VeriTier marked "first deploy pending", and a link to the runbook. `AGENTS.md`: the platform now
   covers three apps, and the contract is `docs/app-platform-contract.md` in this repository.
7. `docs/decisions.md`:
   - INF-D-035: VeriTier's Compose file, derived from `c366670`, with the differences above and why.
   - INF-D-036: the two changes of B6 for new apps.
8. Leave `docs/operating-state.md` alone: it changes after the deploy, with the owner's report.

Do not change the runbook's steps. Report anything in it that contradicts the repository.

## Checks
- `docker compose --env-file apps/veritier/.env.example -f apps/veritier/docker-compose.yml config -q`, and the "every
  variable is required" check of `ci.yml`.
- `pwsh scripts/check-drift.ps1`: six `OK` lines.
- Render the file and compare it with `apps/vestalign/`: report every difference in structure.
- Prove the drift check once: remove one key in a copy and see it fail.
- PSScriptAnalyzer, Pester and actionlint green.

## Acceptance
- No `ports`, `container_name`, labels or `dokploy-network` in the file; `web` is not on the database network.
- CI's jobs pass for the three apps.
- Close-out block as in `AGENTS.md`, with the PR body in `.git/pr-body.md`. Use `git branch -D` after the merge, because
  squash merges leave the branch unmerged for Git.

## Commit plan
1. `docs: add the VeriTier first-deploy brief and runbook`
2. `feat: add the VeriTier Compose file and its checks`
3. `docs: update add-app and record the decisions`
