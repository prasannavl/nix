# pvl-a1 IBus Wayland IM Breaks Keyboard Focus in niri

## Symptom

Two regressions in the niri session, both starting the week of 2026-11-22:

- Google Chrome (Wayland-native, 158.x) silently loses keyboard input; a click
  on the window is needed before typing works again.
- A WebAuthn PIN prompt (passkey) never receives keystrokes at all, so the PIN
  cannot be entered.

No `WindowFocusChanged` events accompany the Chrome failure: niri's focus is not
moving, keys are being swallowed.

## Root cause

`i18n.inputMethod.ibus.waylandFrontend = true` (added by `6369d60bf` "feat(pvl):
enable local voice dictation", 2026-11-18) plus the Home Manager
`~/.config/autostart/ibus-daemon.desktop` override running
`ibus start --type wayland`.

- The override becomes `app-ibus-daemon@autostart.service`; it execs
  `ibus-ui-gtk3 --enable-wayland-im --exec-daemon → ibus-daemon --xim --panel
  disable`,
  which binds niri's `zwp_input_method_v2`.
- niri then routes keyboard focus for text-input surfaces through the input
  method keyboard grab, and the IM must forward keys back.
- ibus repeatedly fails to create the context
  (`ibus-ui-gtk3: Create input context failed: Operation was cancelled`, 679 +
  1444 events on the 2026-11-22 and 2026-11-25 boots, 0 on every earlier boot),
  and while it holds a grab without a working context keys are dropped.
- The frontend is pure overhead here: only `simple`, `gtkpanel`, `gtkextension`,
  `dconf` components are installed — no input engine. The unit still burned
  46m47s CPU in 5d9h.

The unit only ever ran from the 2026-11-22 15:08 boot (the first boot after the
Home Manager change was activated), matching the symptom onset exactly.

## Repair

`ab/system/desktop/wm.nix` no longer sets `waylandFrontend`; the autostart
override and its `osConfig.i18n.inputMethod.package` binding are removed from
`users/pvl/wm/default.nix`.

After the change niri/sway fall back to the stock NixOS autostart entry
(`ibus-daemon --daemonize --xim`, `NotShowIn=GNOME;KDE;`), i.e. XIM only, no
input-method grab. GNOME keeps its own IBus lifecycle via `ibus.service`.

Voice dictation is unaffected: text injection uses `uinput`, not IBus.

## Validation

Live check on the running session (2026-12-01): stopping
`app-ibus\x2ddaemon@autostart.service` immediately restored typing in Chrome and
in the WebAuthn PIN prompt; `Create input context failed` dropped to zero.
Confirm after the next activation that no `ibus-ui-gtk3 --enable-wayland-im`
process runs and that `Create input context failed` stays absent.

Restore command if needed:
`systemctl --user start 'app-ibus\x2ddaemon@autostart.service'`.
