# Opt-in only. Repository manifests supply their own named leaves, never `all`.
{
  ab,
  pkgs,
  repositorySuites ? {},
  ...
}: let
  validate = ab.core.validation.mk "extendedChecks";
  packageArgs = {
    inherit pkgs;
    ab = ab.core.mk {inherit pkgs;};
  };
  shared = {
    bun-repro = import ./tests/repository/bun packageArgs;
    website-portability = import ./tests/repository/website-portability.nix packageArgs;
    website-telemetry-browser = import ./tests/repository/website-telemetry-browser.nix {inherit pkgs;};
  };
  suites = validate.mergeUniqueAttrs "suite names" [shared repositorySuites];
in
  pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (
    assert validate.require (!(suites ? all)) "'all' is reserved for the aggregate";
      suites // {all = pkgs.linkFarm "extended-checks" suites;}
  )
