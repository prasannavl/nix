# Pi Web UI over Tailscale

`pvl-l5` moved from a manual loopback process to a declarative tailnet service
on 2026-09-26. Both `pvl-a1` and `pvl-l5` now run Pi Web.

## Module and access

- `hosts/{pvl-a1,pvl-l5}/services/pi-web.nix` import AZ's
  `ab.services.piWeb.nixos` with the local `lib/ext/pi/pi-web` package and
  default user `pvl`. Each instance uses that user's home and Pi agent state.
- `tailnetAccess = true` binds `0.0.0.0:30141` and adds an accept rule only on
  `tailscale0`. Tailscale encrypts the transport. Pi Web rejects unknown `Host`
  headers, so `allowedHosts` includes the short and full MagicDNS names.
- From the tailnet: `http://pvl-a1:30141/` or `http://pvl-l5:30141/`. The full
  names under `tailcaaad.ts.net` also work, as does `http://100.100.10.2:30141/`
  for L5.
- Stop any manual instance before activating to avoid a port conflict. Pi Web
  can run tools and edit files as the service user. To require a password,
  supply `PI_WEB_PASSWORD` via `services.pi-web.environmentFile` (e.g. from
  agenix).

## Service PATH and restarts

AZ sets `systemd.services.pi-web.path` to `/etc/profiles/per-user/<user>` and
`/run/current-system/sw`. NixOS adds their `bin` and `sbin` directories, user
first, without the default systemd tail or `/run/wrappers`. New tool calls find
`git`, `rg`, `ps` and `nix` through the active profiles.

Embedding the profile store paths in the unit restarted Pi Web and interrupted
its jobs even when only the Git revision in `nixos-version` changed. Switching
to the stable paths changes the unit once: finish active jobs before the first
activation. Subsequent profile changes alone leave the unit unchanged.
`ExecStart` still pins the server package, so server upgrades and unit changes
retain normal NixOS restart behavior.

## Validation

```console
nix build --no-link .#checks.x86_64-linux.pvl-pi-web
for host in pvl-a1 pvl-l5; do
  nix eval ".#nixosConfigurations.$host.config.systemd.services.pi-web.environment.PATH"
  nix eval ".#nixosConfigurations.$host.config.systemd.services.pi-web.serviceConfig.ExecStart"
done
```
