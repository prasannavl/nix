# pvl Tailnet Firewall Trust

Date: 2026-12-06

## Decision

`pvl-a1`, `pvl-l5` and `pvl-x2` trust the Tailscale interface
(`config.services.tailscale.interfaceName`, i.e. `tailscale0`) in the host
firewall. Any tailnet node can reach any listening local port by MagicDNS name
or tailnet address; no per-service firewall rule is needed for tailnet-only
access.

Tailscale ACLs are now the only gate for those ports. A node added to the
tailnet (including tagged CI/VM nodes) gets the same full-host reachability as
the user's own devices unless the ACL restricts it.

## Scope

- Trusted interface only, not `firewall.enable = false`: non-Tailscale
  interfaces (LAN, WAN, bridges) keep their existing rules.
- Tailnet input still passes the NixOS reverse-path filter first. Both hosts run
  `services.tailscale.useRoutingFeatures` `client`/`both`, which maps to
  `checkReversePath = "loose"`; see `pvl-tailnet-rpfilter-2026-06.md`.
- `pvl-x2` keeps global `allowedTCPPorts` for `443`, `8443`, and `5000`. Those
  remain reachable from non-tailnet interfaces; this change does not scope them.
  `config/pvl/nix-caches.nix` consumes `http://pvl-x2:5000`, so scoping it needs
  a check of how each consumer resolves that name.
- `pvl-a1` and `pvl-l5` also still trust the stale `p2p-*` pattern; it is
  unrelated to Tailscale and was left untouched.
- The `services.pi-web` `tailnetAccess` rule
  (`iifname "tailscale0" tcp dport
  <port> accept`) is now redundant on these
  hosts but harmless and still correct for tailnet-only hosts without blanket
  trust.
