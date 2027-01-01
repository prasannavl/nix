{
  az,
  pkgs,
  outputs,
  standardOutputs,
  packagesFor,
  host,
  fleet,
  inventory,
  repositoryConfig,
  crane,
  ...
}: let
  ab = az.lib;
  args = {inherit ab pkgs;};
  integration = import ./tests {inherit az pkgs host;};
  policy = import ./tests/repository/pvl {inherit az pkgs outputs host fleet inventory repositoryConfig crane;};
  system = pkgs.stdenv.hostPlatform.system;
  upstream = az.packages.${system} or {};
in
  (ab.core.validation.mk "Pvl checks").mergeUniqueAttrs "checks" [
    integration
    (import ./tests/repository {inherit pkgs az outputs standardOutputs packagesFor;})
    policy
    {
      lib-flake-repository-config = ab.repo.testing.repositoryConfig {inherit pkgs repositoryConfig;};
      lib-flake-configuration-family = import ./tests/repository/config-family.nix args;
      lib-update-helper-repository = import ./tests/repository/pvl/update {
        pkgs = pkgs;
        inherit (outputs.tasks) update;
      };
      pvl-nix-builder-gc-defaults = import ./tests/pvl/nix-builder-gc-coordination.nix {
        inherit pkgs;
        inherit (host) ab;
      };
    }
    (pkgs.lib.optionalAttrs (upstream ? az-agent) {
      pvl-az-tools = assert builtins.all (name: outputs.packages.${name}.drvPath == upstream.${name}.drvPath) ["az-cli" "az-agent" "nixbot"];
      assert outputs.apps.az.program == az.apps.${system}.az.program;
      assert outputs.apps.nixbot.program == az.apps.${system}.nixbot.program;
        pkgs.runCommand "pvl-az-tools" {} ''
          test -x ${upstream.az-agent}/bin/az-agent
          test -x ${upstream.az-cli}/bin/az
          test -x ${upstream.nixbot}/bin/nixbot
          touch "$out"
        '';
    })
  ]
