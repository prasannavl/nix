# Nixpkgs and Home Manager upgrades

## Current release

- All seven hosts, root packages, development shells, shared Incus images and
  child wrappers use the 26.11 release. AZ supplies the default input set;
  `lib/root.nix` and `hosts/default.nix` need no release selection.
- Preserve the installed system and home `stateVersion` values (`25.11`).
  Release selection is independent of persistent state.
- Keep [Noctalia 5](../hosts/pvl-noctalia-module-2026-04.md) and Niri on the
  same Nixpkgs as the host. Mixing Qt and Mesa across releases broke rendering
  on A1. Check rendering and launcher IPC in both Niri and Sway.
- Build the Python 3.14 manual from `Doc/` for its relative search scorer. The
  Cargo hook uses system libraries, including SQLite for Voxtype and AWS-LC,
  libgit2, Oniguruma and zlib for `tuicr`.

## Staging a release

- Select a coherent set of inputs at host construction, before module
  evaluation. For a staged rollout, use AZ's `fleet.inputSets` and pass the
  candidate to `mkNixosSystem` only for the selected hosts. Do not override
  `nixpkgs.pkgs` or Home Manager in a late module.
- After host acceptance, promote the tested revisions, not newer branch tips.
  Retire temporary aliases and selectors together. Run the pinned AZ updater's
  `child-refs --write` and `--check` with `lib/update-policy.nix` serialized as
  JSON. Check [input ownership](root-flake-nixpkgs-input-ownership-2026-08.md),
  child parity, shared images and host toplevels.
- Check the active set and both releases without overrides:

```bash
nix eval --no-write-lock-file --json .#nixosConfigurations --apply '
  builtins.mapAttrs (_: c: {
    set = c._module.specialArgs.inputSet.name;
    nixos = c.config.system.nixos.release;
    home = c.config.home-manager.users.pvl.home.version.release;
  })'
```

- All targets are `x86_64-linux`. An evaluation is not a build, acquisition or
  activation. Prepare each new system path separately. AZ uses the active
  generation's Podman to access the store during preparation; do not patch
  generated plans or migrate storage in this step.

## Per-host handoff

1. Keep the previously accepted revision, system path, boot entry and tested
   state backups for each host. Check free space, swap, AC and recovery access.
   Podman 6 drops BoltDB, iptables and slirp4netns. Check rootful and active
   rootless stores and networks as their owners. Stop for a separate migration
   if a store still needs SQLite conversion or a container uses slirp4netns.
   Allow a maintenance reboot for stale firewall rules. The candidate allows DNS
   on `podman*`; verify custom bridges, name resolution and published ports.
2. Build the exact signed target without activating:
   `nix build --no-link --no-write-lock-file ".#nixosConfigurations.${host}.config.system.build.toplevel"`.
   Follow
   [routine operator deploy](../../playbooks/nixbot-deploy.md#routine-operator-deploy).
   Review the **whole** plan: guests can pull in parents. A1 is independent; X2
   owns the controller/cache and Incus. Check X2 before each Vlab branch, and
   the corresponding Vlab before VK. L5 needs its own optional-host window.
3. Verify agent admission, receipt, current and persistent targets, services and
   recovery before advancing. On physical hosts also verify the booted kernel
   after reboot, graphics, greeter/logout/login and suspend. On guests verify
   attached state, SSH, DNS and parent reconciliation. Stop on drift; use the
   deployment recovery procedure. A generation rollback does not restore mutable
   application or container data.
