# Tailscale policy

[`policy.hujson`](policy.hujson) is the access policy of the tailnet that reaches `ms-prod-1` (INF-D-011). It is
documentation-as-code: **the owner pastes it** in the Tailscale admin console → Access controls, replacing the default
allow-all, and runs its tests there. Nothing in this repository or in CI applies it.

| Source | Destination | Why |
| --- | --- | --- |
| `autogroup:member` (the owner's devices) | `tag:prod:*` | SSH and admin access to the VPS |
| `tag:ci` (ephemeral GitHub Actions runners) | `tag:prod:3000` | Dokploy's API, for `POST /api/compose.deploy` |

The policy tests prove that `tag:ci` reaches `tag:prod:3000` and is denied `tag:prod:22` and `tag:prod:5432`.
Traffic not listed is denied. CI calls the VPS by its MagicDNS name `ms-prod-1`; the policy names it by its tag, so no
IP is committed.

Order when applying (B1 in [`docs/runbooks/v3-ops.md`](../docs/runbooks/v3-ops.md)): paste the policy and run its
tests **first**, then apply `tag:prod` to `ms-prod-1`, then check `ssh prod` in a new terminal before closing the old
one. A tagged node loses its user owner and its key no longer expires.

When this file changes, paste it again and rerun the tests; the console is the live copy.
