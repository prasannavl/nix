# auto-power-profile

Foreground Linux watcher for UPower and power-profiles-daemon. On an observed
AC/battery transition it selects **Power Saver on battery** or **Balanced on
AC**. No polling or persistent state.

- Startup, reboot, and watcher restart: establish a baseline without setting a
  profile. Changes while the watcher was offline are not replayed.
- No response to manual changes or profile hold releases. Skip an edge if there
  is an active hold, the profile daemon is unavailable, or the write fails. A
  subsequent observed edge can try again.
- UPower loss discards the baseline; its first reading after return establishes
  a fresh one. System bus loss exits nonzero so a supervisor can restart the
  watcher.
- Only one write per observed edge. The daemon does not offer an atomic
  compare-and-set against a simultaneous manual write; the last write wins.

From the repository root:

```sh
nix build .#auto-power-profile
./result/bin/auto-power-profile --dry-run
```

`--dry-run` asks the already-running UPower daemon for the target and exits
without setting a profile. Omit it to start watching; the caller needs
permission to change profiles. The package does not modify host configuration or
control Chrome.

## NixOS service

Import `nixosModules.auto-power-profile` from the repo flake (or the package
flake), then opt in on the target host. For a flake input named `nix`:

```nix
{
  imports = [inputs.nix.nixosModules.auto-power-profile];
  services = {
    upower.enable = true;
    power-profiles-daemon.enable = true;
    auto-power-profile.enable = true;
  };
}
```

Importing the module alone does not enable anything. The watcher starts at boot
and systemd restarts it after a failure. Neither startup nor recovery sets a
profile; only a subsequent observed source change can do so. Inspect the unit
with `systemctl status auto-power-profile.service` and
`journalctl -b -u auto-power-profile.service` after activation.

One line per observed source transition, including changes, no-ops, and skipped
attempts. Startup and duplicate source notifications are quiet. For example:

```text
AC -> battery: profile balanced -> power-saver
battery -> AC: profile power-saver -> balanced
AC -> battery: kept balanced (profile held; wanted power-saver)
```
