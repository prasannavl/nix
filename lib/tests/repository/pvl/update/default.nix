{
  pkgs,
  update,
}: let
  repo = ../../../../..;
  inventory = import update.imageQuery {
    edge = {
      _module.specialArgs = {
        stack.name = "pvl";
        inputs.az = {
          outPath = "/framework";
          rev = "abc";
        };
      };
      config.services.podman-compose.pvl.instances = {
        direct.source = /framework/nginx/compose.yaml;
        rendered = {
          source = "rendered";
          imageUpdateManifest = /framework/web/compose.yaml;
        };
        inline.source = "inline";
      };
    };
  };
  instances = inventory.edge.podmanSources.pvl;
in
  assert inventory.edge.stackName == "pvl";
  assert inventory.edge.imageInputs.az
  == {
    root = "/framework";
    rev = "abc";
  };
  assert instances.direct.sourcePath == "/framework/nginx/compose.yaml";
  assert instances.rendered.sourcePath == "/framework/web/compose.yaml";
  assert instances.inline.sourcePath == null;
    pkgs.runCommand "update-helper-repository-test" {
      nativeBuildInputs = [pkgs.nix pkgs.python3];
      AZ_UPDATE_SUPPORT = update.support;
      NIX_REMOTE = "dummy://";
      PYTHONDONTWRITEBYTECODE = "1";
    } ''
      python ${repo}/lib/tests/repository/pvl/update/test_update_helper_repository.py
      touch "$out"
    ''
