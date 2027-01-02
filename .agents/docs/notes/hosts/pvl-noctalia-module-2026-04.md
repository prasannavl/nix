# pvl Noctalia module

## Ownership

- `users/pvl/noctalia/` imports the selected host's Noctalia 5 Home Manager
  module. Use the same tagged shell in both input sets, following each set's
  nixpkgs. No Quickshell or cross-release Qt package.
- `programs.noctalia.settings` generates and validates `noctalia/config.toml`.
  `colorscheme.nix` supplies both Monochrome variants via `customPalettes`. Do
  not copy v4 JSON, downloaded plugins or generated colors into the repo. If the
  GUI disagrees with Nix, inspect `$XDG_STATE_HOME/noctalia/settings.toml`
  (default `~/.local/state/noctalia/settings.toml`); runtime overrides win.
- Keep upstream's wrapped `noctalia.service`, readiness notification and config
  restart triggers. Start it only on the matching Sway or Niri display-ready
  target. `Mod+Space` runs `noctalia msg panel-toggle launcher` with Fuzzel
  fallback; `Mod+D` reverses the order. `Mod+Z` restarts Kanshi and Noctalia.
  Typing in Niri overview opens the launcher. Launching an app closes the
  overview. Terminal apps use `wm-terminal`. Both clipboard and launcher
  selections copy without sending paste keystrokes.

## v4 to v5

- Preserve launcher and dock pins, all-output dock visibility on Sway, workspace
  scrolling and session shortcuts `1`–`8`. Hibernate and userspace reboot use
  explicit systemd commands. Swayidle owns locking before suspend.
- Use the default regular login box on A1. Select compact boxes for L5 and the
  LG ultrawide by model from `wm/outputs.nix`: v5 matches each field separately,
  not the compositor's combined make/model/serial. Saved widget order overrides
  new defaults.
- Keep the bar opaque: attached panels inherit its opacity even in solid mode.
  Use native UI scale, borderless controls and high-contrast Monochrome text.
  The month grid keeps week numbers; toggle the optional events pane from the
  calendar header. Deduplicate events and show their locations.
- `bar.nix` keeps the launcher, workspaces and media on the left. Center World
  Clock, the date capsule and caffeine. Keep the editor's IDs when changing
  capsule membership. Use Control Center for system stats and weather.
  Middle-click on empty bar space opens the launcher; widgets keep their own
  actions. Control Center opens next to the clicked widget. Media expands on
  hover. `control-center.nix` uses the six v5 slots; right-click Wi-Fi for
  network details. No direct airplane-mode shortcut or v4 card ordering.
  Fixed-width text, Bluetooth polling and notification formatting use v5
  defaults.
- `plugins.nix` enables Kaomoji, Screen Recorder, World Clock and Timer from the
  locked `noctalia-plugins` input. Update that input deliberately, not via
  in-session downloads. Keep the recorder's portal, 60 fps H.264 and Opus
  settings.
- Group notifications by app and retain history for 96 hours. Dismissal removes
  a toast from history. Notifications and OSD appear at top right. Niri excludes
  `noctalia-notification` popups from screencasts. Browser and Discord filters
  suppress duplicate notification sounds, not the notifications.

## Acceptance

- Build the target and lint each enabled plugin with
  `noctalia plugins lint <directory>`. In a fresh WM session check
  `systemctl --user status noctalia`, `noctalia msg status`,
  `noctalia msg plugins list`, launcher toggle, dock, clock, weather, audio,
  brightness and a portal recording. Check that the service stops on logout. Do
  not run v4 and v5 together on the same display.
