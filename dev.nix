# nix develop -f dev.nix default | nix develop -f dev.nix rust --command cargo build
let
  inputs = import ./lib/inputs.nix;
  ab = inputs.az.lib;
  source = name: inputs.${name}.outPath;
  pkgs = import (source "nixpkgs") {
    system = builtins.currentSystem;
    config = {};
    overlays =
      [(import ./lib/overlays/unstable.nix {inputs.unstable = source "unstable";})]
      ++ ab.core.toolchainOverlays {};
  };
  worktree = ab.repo.worktree {pkgs = pkgs;};
in
  (import ./lib/dev-shells.nix {
    inherit ab pkgs worktree;
    agenix = (pkgs.extend (import (source "agenix" + "/overlay.nix"))).agenix;
  })
  // {inherit worktree;}
