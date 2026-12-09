# Traefik — HTTP to HTTPS redirect (INF-D-020)

Dokploy runs Traefik as the edge proxy of `ms-prod-1`. In V2 the owner added an HTTP→HTTPS redirect by hand on the
`web` entrypoint of Dokploy's static configuration `traefik.yml` (D-503). This page records that change so it can be
reapplied.

## Where
Dokploy → **Traefik File System** → `traefik.yml` (on the host: `/etc/dokploy/traefik/traefik.yml`).

## The live `entryPoints` block (verbatim)
```yaml
entryPoints:
  web:
    address: :80
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
          permanent: true
  websecure:
    address: :443
```
`traefik.yml` is static configuration: after editing it, restart Traefik (Dokploy → Settings → Web Server → Traefik →
Reload).

## Check
```powershell
pwsh scripts/verify-release.ps1 -Url https://finguard.marcosoria.dev -Sha <full sha>
```
The `http-redirect` line is `PASS` (a 301/308 to `https://<host>/`). Same for `vestalign.marcosoria.dev`.

## Backup and upgrades
- The Dokploy Web Server backup (daily, prefix `dokploy/`, INF-D-015) includes `/etc/dokploy`, so this file is
  covered.
- A Dokploy upgrade or a "reset Traefik config" can rewrite `traefik.yml`. After either, compare the `entryPoints`
  block with the one above and run the check ([`maintenance.md`](maintenance.md)).
