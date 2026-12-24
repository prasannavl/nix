{
  pkgs,
  ab,
}: let
  config =
    (import (pkgs.path + "/nixos/lib/eval-config.nix") {
      inherit pkgs;
      system = pkgs.stdenv.hostPlatform.system;
      specialArgs = {inherit ab;};
      modules = [
        ../../profiles/policy/gc-coordination.nix
        ../../profiles/policy/nix-builder.nix
        {services.nix-builder-gc-coordination.enable = true;}
      ];
    }).config;
in
  assert config.nix.settings.min-free == 0;
  assert config.nix.settings.max-jobs == 16;
  assert config.nix.settings.cores == 0;
  assert config.nix.settings.http-connections == 16;
    pkgs.runCommand "pvl-nix-builder-gc-defaults-test" {} ''
      touch "$out"
    ''
