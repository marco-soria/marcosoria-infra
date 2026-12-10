# Brief #32 — Phase 6 close-out: final docs, decisions and release `v2.0.0-vps` (FinGuard + marcosoria-infra)

Two short sessions, one per repository. Docs only: no code, no workflow changes, no Azure/VPS/Dokploy calls.

| Part | Repository | Branch | PR title (exact) |
| --- | --- | --- | --- |
| A | `finguard` | `docs/phase-6-close-out` | `docs: close Phase 6 with the VPS deployment view, final status and release notes` |
| B | `marcosoria-infra` | `docs/v3-close-out` | `docs: record the V3 close-out and the operating state of the platform` |

How to run each part (PowerShell 7, from the repo root):
1. `git switch main; git pull --ff-only`; save this file as `docs/briefs/brief-32-phase-6-close-out.md`.
2. `claude` → `Read docs/briefs/brief-32-phase-6-close-out.md and execute Part A` (or `Part B`). `Present your plan first and wait for my approval.`
3. After each merge, the owner steps at the end of that part.

---

## Facts to record (owner reports, 2026-12-09)
- V2: both apps live on `ms-prod-1` (netcup VPS 1000 G12.5, Manassas, Ubuntu 24.04.5, Docker 28.5.0, Dokploy v0.31.8)
  behind Dokploy's Traefik with Let's Encrypt; shared PostgreSQL 18 (pgvector) with one database and one role per app;
  networks and ports as designed; real client IP through two proxies proven (21st anonymous request 429 from one IP,
  200 from another).
- V3: CI deploys through Tailscale (`tag:ci` → `tag:prod:3000` only) and Dokploy's API, verified 8/8 by
  `verify-release` (FinGuard `73b0e8ab892071fc75bbed640fb75bf4e45a2e2d`, VestAlign `9e022e0c…`); rollback by full SHA
  proven on FinGuard (`057c8fd…` and back to `main`).
- Backups: R2 bucket `ms-prod-backups` (7-day bucket lock), daily dumps per database at 08:00 UTC and the Dokploy Web
  Server backup with its encryption key at 08:30 UTC; freshness check 3/3; a restore of the VestAlign database proven
  in `vestalign_verify` (tables present; count comparison still open).
- Monitoring: UptimeRobot on `/health` of both apps, 5-minute interval, email alerts.
- R-74 closed: a 9.0 MB upload went through Traefik in 1.96 s.
- Memory at rest after V2: host 1.9 GiB used of 7.7 GiB; FinGuard api ~330 MiB (limit raised to 768m), VestAlign api
  ~132 MiB, PostgreSQL ~76 MiB, Dokploy ~0.6 GiB.

## Decisions delta to append (both repos, with each repo's own ID scheme)
FinGuard `docs/decisions.md` (after D-509 / R-74), session 56:
| ID | Decision | Notes |
| --- | --- | --- |
| D-510 | V3 closed: CI deploys through Tailscale and Dokploy verified for both apps; rollback by full SHA proven | Owner report 2026-12-09 |
| D-511 | Backups running (daily per database + Dokploy Web Server with encryption key to R2, 7-day lock); freshness 3/3; VestAlign restore proven | |
| D-512 | UptimeRobot monitors on `/health` for both apps | |
| D-513 | Phase 6 closed; release `v2.0.0-vps` marks the VPS version; FinGuard enters maintenance mode (monthly checklist in `marcosoria-infra`) | This brief |
| R-74 | Closed: 9.0 MB upload through Traefik in 1.96 s | |
| Open | Count-comparison restore drill for VestAlign and one for FinGuard; UptimeRobot DOWN/UP test alerts; calendar reminders for the Dokploy API keys (1 year) and R2 tokens | First monthly maintenance |

`marcosoria-infra` `docs/decisions.md`: the same content as INF IDs (next free INF-D number), plus "INF-D: platform in
operation; maintenance monthly per `docs/runbooks/maintenance.md`".

---

## Part A — `finguard`
1. **README**
   - Status section: Phase 6 **Done** (VPS, December 2026), with one line per phase 0–6.
   - Replace both "Live demo" lines with one line near the top: "Live demo: https://finguard.marcosoria.dev (VPS,
     deployed from `main` by CI). Azure version: release `v1.0.0-azure` and the videos."
   - Rename the "Azure" section to "Deployment" with two short subsections: **VPS (current)** (shape: Traefik →
     `web` → `api` → shared PostgreSQL; CI deploy; backups; monitoring; links to `vps-deploy.md` and to
     `marcosoria-infra`) and **Azure (archived)** (one paragraph, link to the release and `azure-setup.md`).
   - Documentation list: replace "Phase 6 handover" with "Operations (VPS)" → `docs/runbooks/vps-deploy.md` and the
     infra repo runbooks.
2. **Architecture**: `docs/architecture/overview.md` gets a "Deployment view (VPS)" section with a Mermaid diagram:
   Internet → Traefik (Dokploy, TLS) → `finguard-web` (nginx) → `finguard-api` → `pg` (shared PostgreSQL) and,
   off-path, GitHub Actions → GHCR and GitHub Actions → Tailscale → Dokploy API, Dokploy → R2 backups, UptimeRobot →
   `/health`. No IPs, ids or secrets.
3. **Phase 6 handover**: mark `docs/phase-6-handover.md` as closed at the top (one paragraph: what shipped, where it is
   documented now); keep the body as history.
4. **Contract**: `docs/vps-joint-deploy-contract.md` — header note "v5, final for Phase 6"; FinGuard status table
   heading "after V3", every row Met.
5. **Release notes**: `.github/release-notes/v2.0.0-vps.md` — what it is, live URL, architecture summary, how it is
   deployed and operated (links), what changed since `v1.0.0-azure` (Compose shape, precomputed AI context, version
   endpoints, build-once images, CI deploy), known open items (the "Open" row above).
6. **Decisions**: append the FinGuard delta above.
7. Checks: markdown links resolve (relative paths), Mermaid renders (GitHub syntax), no secrets/ids/IPs.
   Commit plan: `docs: describe the VPS deployment and close Phase 6`, `docs: add v2.0.0-vps release notes and the
   decisions delta`.

**Owner steps after merge (Part A)**
```powershell
git switch main; git pull --ff-only
git tag -a v2.0.0-vps -m "FinGuard on a VPS (Phase 6)"
git push origin v2.0.0-vps
gh release create v2.0.0-vps --title "v2.0.0-vps — FinGuard on a VPS" --notes-file .github/release-notes/v2.0.0-vps.md
```
Then GitHub → repo → About → Website: `https://finguard.marcosoria.dev`.

---

## Part B — `marcosoria-infra`
1. **README**: status "V1–V3 done, in operation"; a short "What runs here" table (platform PostgreSQL, FinGuard,
   VestAlign; hostnames; how each is deployed); links to every runbook; the monthly maintenance pointer.
2. **Operating state**: new `docs/operating-state.md` — a dated snapshot without secrets, ids or IPs: versions (Ubuntu,
   Docker, Dokploy), services and memory limits, networks and subnets, backup schedule/prefixes/retention/lock,
   freshness schedule, monitors, credential **expiry dates as placeholders to fill** (Dokploy keys, R2 tokens), the
   open items. Note at the top: "update this file after every maintenance or platform change".
3. **Decisions**: append the INF delta (see above).
4. Checks: links resolve; compose config and existing CI unchanged.
   Commit: `docs: record the V3 close-out and the operating state`.

**Owner steps after merge (Part B)**: fill the expiry dates in `operating-state.md` with a small follow-up commit
(dates are not secret), and set the calendar reminders.

---

## Out of scope
Code, workflows, VestAlign's repository (its project records its own close-out), new features.
