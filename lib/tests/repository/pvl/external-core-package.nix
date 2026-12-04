{pkgs}: let
  sources = import ./isolated-sources.nix;
  system = pkgs.stdenv.hostPlatform.system;
  coreSource = sources.component "core";
  fixtureSource = sources.fixture "external-core-package";

  fixture = import fixtureSource {
    abCoreSource = coreSource;
    nixpkgsPath = pkgs.path;
    inherit system;
  };

  package = fixture.outputs.packages.default;
  module = fixture.outputs.nixosModules.default;
in
  assert fixture.core.name == "ab-core";
  assert !(fixture.ab ? runtime);
  assert !(fixture.ab ? services);
  assert !(fixture.ab ? repo);
  assert !(builtins.hasAttr "abird-host-agent" fixture.pkgs);
  assert package.pname == "external-core-python";
  assert package.passthru ? nixosModule;
  assert builtins.isAttrs package.passthru.nixosModule;
  assert package.passthru.nixosModule ? __boundModuleFactory;
  assert builtins.isFunction module;
  assert fixture.moduleProbe.package.drvPath == package.drvPath;
  assert fixture.moduleProbe.execStart == "${package}/bin/external-core-python";
  assert fixture.moduleProbe.registeredUnits
  == [
    {
      name = "external-core-python";
      scope = "system";
      unit = "external-core-python.service";
      user = null;
    }
  ];
    pkgs.runCommand "abird-external-core-package-fixture" {
      nativeBuildInputs = [pkgs.ripgrep];
    } ''
      set -euo pipefail

      test -x ${package}/bin/external-core-python
      test "$(${package}/bin/external-core-python)" = "external ab-core fixture"

      bash ${./audit-fixture-source.sh} 'ab/(runtime|services|repo|stack)|hosts/|config/|lib/flake' ${fixtureSource}

      touch "$out"
    ''
