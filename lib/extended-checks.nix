# Opt-in only. Repository manifests supply their own named leaves, never `all`.
{
  pkgs,
  repositorySuites ? {},
  ...
}: let
  validate = (import ../ab).core.validation.mk "extendedChecks";
  shared = {
    bun-repro = import ./tests/repository/bun {inherit pkgs;};
    website-portability = import ./tests/repository/website-portability.nix {inherit pkgs;};
    website-telemetry-browser = import ./tests/repository/website-telemetry-browser.nix {inherit pkgs;};
  };
  suites = validate.mergeUniqueAttrs "suite names" [shared repositorySuites];
in
  pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (
    assert validate.require (!(suites ? all)) "'all' is reserved for the aggregate";
      suites // {all = pkgs.linkFarm "extended-checks" suites;}
  )
