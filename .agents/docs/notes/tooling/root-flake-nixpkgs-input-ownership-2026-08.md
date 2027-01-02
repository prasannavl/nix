# Root Flake Nixpkgs Input Ownership

## Context

The Pvl root owns two channels:

- `nixpkgs` and `home-manager` track 26.11 for all hosts, shared images and
  tooling. Child wrappers match the root source references.
- `unstable` is the separately consumed `nixos-unstable` package set.

AZ and `llm-agents` own their upstream Nixpkgs pins. They do not select the Pvl
release. Do not retarget those dependencies as part of a host upgrade.

## Ownership Rule

Dependencies that expose a `nixpkgs` input must follow the root Nixpkgs unless
the repository has a documented compatibility reason to own a separate package
set. Declare that contract in `flake.nix`; do not normalize generated node names
by editing `flake.lock` directly.

`nixos-hardware` therefore uses:

```nix
nixos-hardware = {
  url = "github:nixos/nixos-hardware";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Do not make `unstable` follow `nixpkgs`: it is a first-class root input with a
different channel and consumer contract.

## Validation

After changing root inputs, regenerate the lock with `nix flake lock`. Inspect
`nodes[.root].inputs` and follow those edges rather than counting Nixpkgs nodes:
AZ, the agents input and GNOME extension compatibility packages can have their
own pins. Check the Home Manager follows edge, the child wrapper refs and the
[release handoff](selective-nixpkgs-home-manager-upgrade-2026-06.md). Validate
the evaluated graph and root outputs with:

```bash
nix flake metadata --json .
nix --option allow-import-from-derivation false flake check --no-build .
```
