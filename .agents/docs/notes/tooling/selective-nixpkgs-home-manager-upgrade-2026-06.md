# Selective Nixpkgs and Home Manager Upgrades

## Context

Selective host upgrades must happen at host construction time, before NixOS
module evaluation chooses `pkgs`, overlays, Home Manager, agenix, and disko. Do
not implement this as a late host module override of `nixpkgs.pkgs` or Home
Manager options after the system is already constructed.

## 26.11: per-host selection

In `hosts/default.nix`, keep previous opt-ins and add one exact host name at a
time. Start with A1:

```nix
nextHosts = [ "pvl-a1" ];
```

- Listed hosts pass `inputSet = inputSets.next` to AZ's `mkNixosSystem`. The
  others keep `inputSets.default` (26.05). Unknown names fail evaluation.
  Removing a name changes the desired release, not the running system or data.
- `lib/root.nix` maps each host input to its `-next` twin. `flake.nix` owns the
  real follows edges, including Noctalia's nested dependencies and Dotlink's
  Rust overlay. Both NixOS and Home Manager see canonical `inputs` names.
- Keep root packages, dev shells, shared Incus base images and child refs on
  26.05. `unstable` and `llm-agents` keep their independent pins. Neither system
  nor home `stateVersion` changes from `25.11`.

### Release check

AZ `67bc4d2` exposes `inputSets`, rebinds canonical inputs and package modules,
and supports the 26.11 initrd and systemd user-manager options. Verify the
signed Pvl revision with its public AZ pin, without overrides:

```bash
nix eval --no-write-lock-file --json .#nixosConfigurations --apply '
  builtins.mapAttrs (_: c: {
    set = c._module.specialArgs.inputSet.name;
    nixos = c.config.system.nixos.release;
    home = c.config.home-manager.users.pvl.home.version.release;
  })'
```

- Preflight with local AZ: evaluated all seven toplevels and matching Nixbot
  plans on 26.05, mixed A1/Vlab, and all 26.11. Only the two selected
  derivations changed between the default and mixed evaluations. Confirmed
  matching Home Manager, overlay packages and transitive follows. Built the
  mixed Vlab guest, switcher on both releases and five targeted consumer checks.
  No activation.
- Physical closures still need full builds. Budget for downloads and local
  builds. All targets are `x86_64-linux`. `--all-systems` also forces
  unsupported ARM AZ tools, including `nixbot` on the 26.05 predecessor.

### Per-host handoff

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

### Promotion

After all hosts are accepted, promote the tested pair to `nixpkgs` and
`home-manager`, remove temporary twins and `nextHosts`, and synchronize child
refs through the updater. Check the resolved revisions, not just branch names;
do not fold unrelated dependency upgrades into the promotion. Recheck shared
images, child parity and all systems. For precedent, `e5968647f` introduced
temporary profiles and `7429718b7` retired them at the last cutover.

## Historical 26.05 shape

The root flake delegated final output assembly to `lib/flake/root.nix`:

```nix
outputs = inputs:
  (import ./lib/flake/root.nix {inputs = inputs;}).outputs;
```

`lib/flake/root.nix` intentionally exposes only final flake outputs:

```nix
{
  outputs = ...;
}
```

Profile maps, `mkNixosSystem`, stacks, overlays, package outputs, and dev-shell
assembly are local implementation details inside `root.nix`. The root flake
should not grow a second public helper API beside normal flake outputs.

Profiles are coherent input sets. `stable` uses the existing 25.11 inputs.
`next` uses `nixpkgs-next` on `nixos-26.05` plus matching `*-next` inputs for
host evaluation. The raw `unstable` input remains `nixos-unstable` and is not a
host profile.

The PVL repo has additional host-consumed inputs beyond the Abird server repo:
`antigravity`, `p7-borders`, `p7-cmds`, and `noctalia` are consumed by host
packages, overlays, or Home Manager modules. `llm-agents` is currently root
tooling, but it also follows `nixpkgs` and `treefmt-nix`, so it has a
`llm-agents-next` twin to keep profile input sets mechanically complete. These
inputs have `*-next` twins in the `next` profile so a next host does not
accidentally evaluate package or module inputs against stable-follow inputs.

`mkNixosSystem` defaults to:

- `inputProfile = inputProfiles.stable`
- `system = "x86_64-linux"`

Hosts normally omit both. Add `inputProfile = inputProfiles.next;` for canaries
and `system = "aarch64-linux";` only for non-x86 hosts. `pvl-vlab` is the
current PVL next-profile canary.

### Host Manager

`host-manager generate` stays repo-agnostic and emits direct `mkNixosSystem`
entries with an optional explicit `stack = stacks.<name>;`. It does not use
local convenience wrappers and does not emit the default `system`.

### Compatibility Findings

Nixpkgs 26.05 exposed two shared compatibility seams:

- `pkgs.nixVersions.nix_2_33` is not available on newer nixpkgs, so
  `lib/nix.nix` selects `nix_2_34` when present and falls back to `nix_2_33`.
- `services.resolved.extraConfig` is removed on newer nixpkgs, so `lib/mdns.nix`
  uses `services.resolved.settings.Resolve` when that option exists and keeps
  `extraConfig` for stable 25.11.
- GDM 50 renamed the register-timeout constant in `common/gdm-common.h` from
  `REGISTER_SESSION_TIMEOUT` to `REGISTER_DISPLAY_TIMEOUT`. Keep the local GDM
  timeout patch as a guarded `postPatch` substitution in `overlays/gdm.nix`
  instead of a brittle single-context patch file, so stable GDM 49 and next GDM
  50 both build. Keep package-specific overlay tweaks in package-named files
  such as `overlays/gdm.nix` and `overlays/supergfxctl.nix`; reserve
  `overlays/pvl.nix` for the `pvl.*` namespace and its derived package-set
  exports. Validate the GDM-specific failure with
  `nix build --no-link .#nixosConfigurations.pvl-a1.pkgs.gdm`; this caught the
  former failed `gdm-register-session-delay-3s.patch` application and passes
  once the guarded substitution is used.
- Mutter 50 removed `variable-refresh-rate` from the accepted
  `org.gnome.mutter experimental-features` flag set. Keep shared GNOME and GDM
  settings derived from `pkgs.mutter.version`: enable
  `scale-monitor-framebuffer` and `xwayland-native-scaling` for all current
  profiles, and add `variable-refresh-rate` only before Mutter 50.
