# Pkgs

This directory holds repo-local runnable package source trees.

Canonical package definitions live in package-local `default.nix` files. Those
files also own explicit sibling-package dependencies through
`ab.package.withDeps`.

`pkgs/manifest.nix` is root publication metadata only: canonical names/paths,
aliases, root apps and output selectors. It does not restate package dependency
wiring.

Child `flake.nix` files are mechanical wrappers around `lib/project.nix` for
package-local `nix run` / `nix develop`. Nix requires the top-level flake and
its `inputs` to be literal attribute sets, so those standard input declarations
remain visible in each wrapper; package logic and sibling dependencies still
live only in `default.nix`.

The root flake now exports repo-local package installables directly from the
repository package composition, not by auto-discovering child wrapper flakes.

To add a new package:

- create a package-local `default.nix` under `pkgs/` as the canonical package
  definition
- add it to `pkgs/manifest.nix` so the root flake exports it through
  `pkgs/manifest.nix`
- optionally add a package-local `flake.nix` as a wrapper flake for local UX and
  focused local commands
- if you want extra root-flake entrypoints such as `nix run .#<name>`, expose
  them from `pkgs/manifest.nix`

Example projects live under `pkgs/examples/`. Their root flake package names are
prefixed with `example-`.

Externally sourced units live under `lib/ext/` when they follow upstream
(unpatched, pinned release) and under `pkgs/ext/` when this repository owns
their shape (patches, hand-maintained dependency closures, own build logic). A
runtime lock generated with the source pin (`mcpvault`) and a dependency
selected from locked unstable (`gimp-mcp`) do not change ownership. Both are
host overlay packages, not root package outputs; for example, use
`nix build .#nixosConfigurations.pvl-x2.pkgs.gimp-mcp`. `lib/ext/**` is the
reserved non-composition exception inside `lib/**`; it owns source recipes,
pins, and updaters rather than Z assembly. Management style decides the root;
registration in `pkgs/manifest.nix` follows placement. See
[external source units](../.agents/docs/design-patterns/external-source-units.md).

## Current Examples

- `pkgs/examples/hello-python/`: minimal Python hello-world package built from a
  `pyproject.toml` with a local wrapper flake and dev shell
- `pkgs/examples/hello-go/`: minimal Go hello-world package built with
  `buildGoModule` plus a local wrapper flake and dev shell
- `pkgs/examples/hello-node/`: minimal Node.js hello-world package built with
  `buildNpmPackage` plus a local wrapper flake and dev shell
- `pkgs/examples/hello-rust/`: minimal Rust hello-world package with local
  wrapper flake
- `pkgs/examples/hello-rust-isolated/`: isolated Rust hello-world package with a
  package-local workspace and local wrapper flake
- `pkgs/examples/hello-web-static/`: static web asset package for host or
  service reuse with a local wrapper flake and dev shell
- `pkgs/tools/nixbot/nixbot.sh`: controller re-exec entry point. The locked AZ
  input provides `az-cli`, `az-agent` and `nixbot` through
  [the repository package bindings](../lib/project.nix).
- `pkgs/cloudflare-apps/`: aggregate package namespace for the
  `tf/cloudflare-apps` phase
- `pkgs/cloudflare-apps/<app>/`: repo-managed Cloudflare app source trees
- `pkgs/ext/gcp-vms/`: standalone GCP VM bootstrap and NixOS takeover scripts;
  see `.agents/docs/playbooks/gcp-ad-hoc-nixos-bootstrap.md`

## Root Flake Examples

- `nix build .#example-hello-python`
- `nix run .#example-hello-python`
- `nix build .#example-hello-go`
- `nix run .#example-hello-go`
- `nix build .#example-hello-node`
- `nix run .#example-hello-node`
- `nix build .#example-hello-rust`
- `nix run .#example-hello-rust`
- `nix build .#example-hello-rust-isolated`
- `nix run .#example-hello-rust-isolated`
- `nix build .#example-hello-web-static`
- `nix run .#az -- fleet --help`
- `nix run .#nixbot -- --help`
- `nix build .#cloudflare-apps`
- `nix run .#cloudflare-apps-deploy -- --dry`

For root-exported packages, package-owned checks are available through the root
package attr:

- `nix build .#nats-http-bridge.checks.test`

Check the external AZ tool bindings with
`nix build --no-link .#checks.x86_64-linux.pvl-az-tools`.

When addressing a child flake directly by path, checks are system-qualified:

- `system=$(nix eval --raw --impure --expr builtins.currentSystem)`
- `nix build ./pkgs/support/nats-http-bridge#checks.${system}.test`

Inside a child directory, plain `.` uses the child flake directly.

Overlay package example:

- `pkgs."example-hello-rust"`
