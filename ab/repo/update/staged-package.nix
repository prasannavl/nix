# Reuse a unit's canonical package recipe with its staged pin/lock data.
{
  repoRoot,
  packagePath,
}: let
  flake = import ../self-flake.nix {repoRoot = repoRoot;};
  pkgs = flake.inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
in
  pkgs.callPackage packagePath {}
