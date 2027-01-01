# Root Flake Nixpkgs Input Ownership

## Context

The root flake owns two permanent channels and a temporary rollout pair:

- `nixpkgs` and `home-manager` track the default release (26.05) for hosts,
  shared base images and root tooling. Child wrappers match these root refs.
- `nixpkgs-next` and `home-manager-next` track 26.11 for opted-in hosts. Their
  host dependencies follow `nixpkgs-next` through separate flake inputs. Remove
  this set after [promotion](selective-nixpkgs-home-manager-upgrade-2026-06.md).
- `unstable` is the separately consumed `nixos-unstable` package set.

`nixos-hardware` previously kept its upstream `nixpkgs` input instead of
following the root input. That upstream input resolved through the mutable NixOS
unstable channel tarball, so `flake.lock` contained three Nixpkgs source nodes:
the transitive tarball as `nixpkgs`, the root stable channel as `nixpkgs_2`, and
the intentional root `unstable` channel.

## Ownership Rule

Dependencies that expose a `nixpkgs` input must follow their set's Nixpkgs
unless the repository has a documented compatibility reason to own a separate
package set. Declare that contract in `flake.nix`; do not normalize generated
node names by editing `flake.lock` directly.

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
own pins. Check both Home Manager follows, the child wrapper refs and the
[release handoff](selective-nixpkgs-home-manager-upgrade-2026-06.md). Validate
the evaluated graph and root outputs with:

```bash
nix flake metadata --json .
nix --option allow-import-from-derivation false flake check --no-build .
```
