# Automatic power profile package

- [`pkgs/tools/auto-power-profile`](../../../../pkgs/tools/auto-power-profile/README.md)
  is a standalone watcher with an opt-in `nixosModules.auto-power-profile`
  export. Enabled only in the `pvl-a1` NixOS configuration.
- The systemd unit supervises the existing binary and requires UPower and
  power-profiles-daemon. Startup and restart record a baseline without writing a
  profile.
- Boot: want PPD without ordering after it. PPD starts after
  `multi-user.target`; ordering the watcher after PPD caused systemd to skip the
  watcher.
- The watcher logs one line per observed source transition, with the source
  direction and the profile change or reason for leaving it alone.
- Runtime boundaries: UPower `OnBattery` events and power-profiles-daemon's
  `ActiveProfile` property. Only observed source transitions can write; no
  startup write or replay. Tests do not use the live system bus.
- Chrome 158's `chrome://discards` → **Toggle battery saver mode** is manual and
  persistent (Always On or off). This package does not write Chrome preferences
  or change browser settings.
