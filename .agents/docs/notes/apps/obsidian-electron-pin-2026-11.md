# Obsidian Electron pin

## Symptom (2026-11)

Obsidian (unstable package, 1.14.5 store asar) opened a fully black window.
Window existed in niri with title `Obsidian`, no vault, no error dialog. Started
after a nixpkgs bump moved the default `electron` from 41.x to 43.8.3.

## Diagnosis (2026-11)

Reproduced headless in the live session environment:

```bash
env -i HOME=$HOME XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 \
  ELECTRON_ENABLE_LOGGING=1 obsidian --enable-logging=stderr
```

stderr showed main-process unhandled rejections and nothing else:

```text
UnhandledPromiseRejectionWarning: TypeError: Cannot read properties of
undefined (reading 'defineProperty')
UnhandledPromiseRejectionWarning: TypeError: i.webFrame[t] is not a function
```

`--ozone-platform=wayland` was not the problem: the same failure appears with
the wrapper's wayland flags. Screenshot via `grim` confirmed black client area.

## Version matrix (2026-11)

Same store asar, same user data, only the Electron binary changed:

| Electron                  | Result                                      |
| ------------------------- | ------------------------------------------- |
| 43.8.3 (unstable default) | blank window, `webFrame[...]` rejections    |
| 41.9.1                    | renders (1.14.5 and downloaded 1.15.0 asar) |
| 45.2.1                    | renders, only a deprecation warning         |

Pinned `electron_45` on that basis (39–42 were EOL/insecure).

## Current decision (2026-12)

The 45 pin is wrong now. Electron 44.11.5+ and 45.4.0+ regress
([nixos/nixpkgs#594743](https://github.com/NixOS/nixpkgs/issues/594743)): the
main process dies with
`TypeError: Cannot read properties of undefined
(reading 'origin')` and the
vault never opens. 43.8.12 renders 1.15.1 and indexes a vault fine, and 43 is
the major Obsidian's own installer ships; nixpkgs pins the `electron_43` slot
for exactly that reason.

So the overlay inherits `unstable.obsidian` unchanged and follows the slot: no
`electron_*` override. Re-check when the slot moves past 43 (43 EOL) or when the
regression is fixed.

Verified with the repo's headless harness (Xvfb, seeded `obsidian.json`, temp
vault): `obsidian-1.15.1` + `electron-43.8.12` opens the workspace and lists
`note.md`; the same build with `electron-45.4.1` shows the crash dialog.

## Notes

- Obsidian keeps its own updater: `app.asar` (store) is a loader that prefers
  `~/.config/obsidian/obsidian-<version>.asar`. The Electron choice therefore
  has to satisfy both the store asar and auto-downloaded ones.
- `lib/overlays/unstable.nix` still takes `obsidian` from unstable for the
  `md.obsidian.Obsidian` desktop entry; 26.05 ships `obsidian.desktop` with
  `StartupWMClass=md.Obsidian`.
- Unrelated: nixpkgs patches `app.asar` (`corsEnabled: true`) for the internal
  PDF viewer. That patch does not apply to auto-downloaded asars.
