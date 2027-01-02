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

- Preserve launcher and dock pins, all-output dock visibility on Sway and
  workspace scrolling. Show launcher search at the top with app actions. Reveal
  the dock immediately and colorize its launcher icon.
- Disable desktop widgets and Noctalia's lockscreen. Swayidle and compositor
  shortcuts use Swaylock. Noctalia hides the built-in lock action (`1`); keep
  the other session shortcuts (`2`–`8`). Hibernate and userspace reboot use
  explicit systemd commands. Retain the optional compact login layouts for L5
  and the LG ultrawide by model from `wm/outputs.nix`, not the editor's stale
  combined make/model/serial or connector-specific positions.
- Keep the bar opaque: attached panels inherit its opacity even in solid mode.
  Use 115% UI scale, borderless controls, no popup shadows and high-contrast
  Monochrome text. The month grid keeps week numbers; toggle the optional events
  pane from the calendar header. Deduplicate events and show their locations.
- `bar.nix` groups the launcher and workspaces next to media. Center World
  Clock, the date and time capsule, and caffeine. Keep the editor's six capsule
  IDs. Put the clipboard before privacy and the hover-expandable tray on the
  right. Notifications share a group with Control Center. Use Control Center for
  system stats and weather. Middle-click on empty bar space opens the launcher;
  widgets keep their own actions. Control Center opens next to the clicked
  widget. Media expands on hover. `control-center.nix` uses the six v5 slots;
  right-click Wi-Fi for network details. No direct airplane-mode shortcut or v4
  card ordering. Fixed-width text, Bluetooth polling and notification formatting
  use v5 defaults.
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
