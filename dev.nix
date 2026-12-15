# nix develop -f dev.nix default | nix develop -f dev.nix rust --command cargo build
let
  ab = import ./ab;
  source = ab.repo.flake.lockedSource ./flake.lock;
  pkgs = import (source "nixpkgs") {
    system = builtins.currentSystem;
    config = {};
    overlays =
      [(import ./lib/overlays/unstable.nix {inputs.unstable = source "unstable";})]
      ++ ab.core.toolchainOverlays {};
  };
  worktree = import ./ab/repo/worktree {
    inherit pkgs;
    policy = import ./lib/worktree.nix;
  };
in
  (import ./lib/dev-shells.nix {
    inherit pkgs worktree;
    agenix = (pkgs.extend (import (source "agenix" + "/overlay.nix"))).agenix;
  })
  // {inherit worktree;}
