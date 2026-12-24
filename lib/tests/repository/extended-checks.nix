# Check dispatch and aggregate membership without evaluating an extended suite.
{
  lib,
  ab,
}: let
  registry = args: import ../../extended-checks.nix (args // {inherit ab;});
  forPlatform = isLinux: {
    lib = lib;
    stdenv.hostPlatform.isLinux = isLinux;
    linkFarm = _: builtins.attrNames;
  };
  pkgs = forPlatform true;
  shared = registry {inherit pkgs;};
  merged = registry {
    inherit pkgs;
    repositorySuites.fixture = throw "forced an unselected suite";
  };
  rejects = name:
    !(builtins.tryEval (builtins.attrNames (registry {
      inherit pkgs;
      repositorySuites.${name} = null;
    }))).success;
in
  assert shared ? bun-repro && shared ? website-portability && shared ? website-telemetry-browser;
  assert merged ? fixture && !(shared ? fixture);
  assert merged.all == builtins.attrNames (builtins.removeAttrs merged ["all"]);
  assert rejects "bun-repro" && rejects "all";
  assert (registry {
    pkgs = forPlatform false;
    repositorySuites = throw "forced Linux-only suites";
  })
  == {}; true
