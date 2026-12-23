# DeepSeek Harness (dsh) and Web UI over Tailscale

On 2026-12-15 the repository gained the DeepSeek Harness CLI (`dsh`) for user
`pvl` and a pvl-l5 Web UI service exposed to the tailnet through Tailscale
Serve.

## Package

- Use the existing Nixpkgs unstable package `pkgs.unstable.deepseek-harness`
  (`0.2.2-rc.3` in the pinned input), matching how Pi uses
  `pkgs.unstable.pi-coding-agent`. No repository-owned `dsh` package or patch is
  needed.
- Nixpkgs already works around the Nix-built Node getter mismatch with a small
  `dsh-app-boot` shim that uses plain `require` under `--expose-internals`; its
  wrapper passes `--expose-internals` and also provides `pnpm` and `bubblewrap`
  for plugin management.
- `users/pvl/dsh` installs the CLI in the core, dev, and lxc user profiles.

## Parity with Pi

- Shared MCP declarations live in `users/pvl/mcp/default.nix` and write
  `~/.config/mcp/mcp.json` for both Pi and DSH: obsidian, playwright,
  powerpoint, plus blender, gimp, and computer-use-linux on graphical hosts.
- DSH's web profile is declarative, read-only input assembled by
  `users/pvl/dsh`: `~/.dsh/profiles/web` gets Home Manager links for
  `package.json` (pinned deps and bundles), `compatibility.json` (the exact DSH
  runtime exemption), `pnpm-workspace.yaml`, and the plugin packages under
  `node_modules` (`pi2dsh`, `pi-mcp-adapter`, `bladebro`,
  `@deepseek-ai/dsh-subagent-codex`). The profile enables the experimental
  voice-input, auto-review, forge, plugin-market, inspector, and cot-translation
  bundles plus the Codex subagent, sourced from the running DSH installation.
- DSH owns the two mutable files. It rewrites `cordis.yml` on every boot and
  `cordis.patch.yml` is the user's own layer, so neither is managed here; DSH
  creates them as regular files, which is why no activation step is needed
  (symlinking them from the store fails with `EROFS`).
- `dsh-web` orders after `home-manager-pvl.service` so the profile links exist
  before DSH reads them.
- Plugin add/remove through DSH's manager is unavailable in this profile because
  the manifest is a read-only store link; change `users/pvl/dsh` or the owning
  `lib/ext` pins and let the deployment apply them.
- Most other Pi extensions have DSH built-in equivalents: subagents, goals,
  todos, plan/workflow, schedule, background jobs, diff view, session
  management, model discovery, and the plugin manager.
- DSH's optional `experimental-session-search` and `experimental-voice-input`
  bundles remain off by default. Pi-specific extensions such as `pi-tps`,
  `pi-usage`, `pi-stamp`, `pi-notify`, and Herdr's Pi state hook have no DSH
  counterpart.

## Service

- No reusable `ab/services` module: `hosts/pvl-l5/services/dsh-web.nix` defines
  the `dsh-web` systemd unit directly around the upstream package.
- `dsh-web` binds `127.0.0.1:3080`, advertises
  `https://pvl-l5.tailcaaad.ts.net:3080/`, and trusts `pvl-l5` and
  `pvl-l5.tailcaaad.ts.net`. Local access works on `http://127.0.0.1:3080`.
- `dsh-web-serve` is a oneshot that runs
  `tailscale serve --bg --yes --https=3080
  http://127.0.0.1:3080`, fronting
  the loopback listener with Tailscale-managed HTTPS on the tailnet. No
  per-service firewall rule or tailscale assertion is needed.
- `dsh-web` runs as `pvl` in `/home/pvl` and uses the same user-profile plus
  system-profile PATH as `pi-web` so agent shells resolve profile tools.
- `dsh web` authenticates every session with a per-process launch token. The
  journal prints the tokenized URL, for example:

  ```console
  journalctl -u dsh-web -n 50 | grep 'dsh web:'
  ```

  Open the printed URL from any tailnet node to exchange the token for a signed
  browser cookie. `--public-url` only controls the advertised URL; host trust is
  controlled by `--trusted-host`.

## Validation

- The pinned unstable package boots the Web UI on loopback with a temporary
  `HOME` and prints the tokenized launch URL with `web --help` matching the
  service flags.
- A scratch `DSH_HOME` profile built from the Nix-symlinked plugin packages
  loaded `pi2dsh` and `pi-mcp-adapter` and printed the Web UI launch URL.
- Sequential
  `nix eval .#nixosConfigurations.pvl-l5.config.system.build.toplevel.drvPath`
  and `pvl-a1` evaluation succeeded; pvl-l5's `ExecStart` is
  `dsh web --no-open --host 127.0.0.1 --port 3080 --public-url
  https://pvl-l5.tailcaaad.ts.net:3080/ --trusted-host pvl-l5 --trusted-host
  pvl-l5.tailcaaad.ts.net`,
  alongside the `dsh-web-serve` Tailscale Serve oneshot (`--https=3080`).
- No host build, deployment, or commit was performed.
