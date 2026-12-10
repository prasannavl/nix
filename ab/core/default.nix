rec {
  name = "ab-core";
  dependencies = {
    required = [];
    optional = [];
  };

  # Public namespaces bound to one package set.
  mk = {
    pkgs,
    projectRoot ? null,
    treefmtConfig ? null,
    extensions ? [],
  }:
    assert pkgs ? lib; let
      base = {
        build = import ./packaging/build.nix {inherit pkgs paths helper;};
        package = import ./packaging/package.nix {inherit helper scope;};
        platform = import ./platform {
          pkgs = pkgs;
          buildBun = base.build.bun;
          inherit (base.package) installBin;
        };
        tasks = import ./packaging/tasks.nix {helper = helper;};
        web = import ./packaging/web {
          inherit pkgs paths;
          devTools = helper.mkWebParts;
        };
        flake = {
          app = helper.mkPackageApp;
          modules = helper.mkNixosModuleAttrs;
          outputs = helper.mkStdFlakeOutputs;
        };
        nixos = import ./nixos/service.nix {
          mkCore = args: mk (args // {extensions = extensions;});
          inherit projectRoot treefmtConfig;
        };
        toolchains = pkgs.toolchains;
      };

      paths = validationPaths {inherit (pkgs) lib;};
      helper = import ./packaging/pkg-helper.nix {
        defaultPkgs = pkgs;
        inherit projectRoot treefmtConfig;
      };
      scope = import ./packaging/scope.nix {
        pkgs = pkgs;
        ab = bound;
      };
      bound = builtins.foldl' applyExtension base extensions;
      applyExtension = ab: extension: let
        contribution = extension {
          inherit pkgs ab;
        };
      in
        if !builtins.isAttrs contribution
        then throw "ab-core: extension must return an attribute set"
        else (validation.mk "ab-core").mergeUniqueAttrs "extension namespaces" [ab contribution];
    in
      bound;

  validation = import ./validation;
  validationPaths = import ./validation/paths.nix;
  registryModule = ./nixos/registry.nix;
  toolchainOverlays = args: import ./packaging/toolchains.nix args;
  flake = {
    apps = import ./packaging/apps.nix;
    devShells = import ./packaging/dev-shells.nix;
  };
  packageScope = {
    pkgs,
    projectRoot ? null,
    treefmtConfig ? null,
  }: let
    scope = import ./packaging/scope.nix {
      pkgs = pkgs;
      ab = mk {
        pkgs = scope;
        inherit projectRoot treefmtConfig;
      };
    };
  in
    scope;

  project = {
    projectRoot ? null,
    treefmtConfig ? null,
  }:
    import ./packaging/project.nix {
      inherit packageScope projectRoot treefmtConfig;
    };
}
