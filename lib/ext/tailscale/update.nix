# Candidate queries use the repository's actual overlay and toolchain policy.
{
  repoRoot,
  goVersion ? null,
  sourceFile ? null,
}: let
  flake = import (repoRoot + "/ab/repo/self-flake.nix") {repoRoot = repoRoot;};
  pkgs = import flake.inputs.nixpkgs {
    system = builtins.currentSystem;
    config.allowUnfree = true;
    overlays = [flake.overlays.default];
  };
in {
  goToolchainVersion = (pkgs.toolchains.go {version = goVersion;}).pkg.version;
  package = pkgs.tailscale-upstream.override {
    source = (import sourceFile).tailscale;
  };
}
