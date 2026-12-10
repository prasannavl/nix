{pkgs}: let
  abSource = ../../../../ab;
  sources = import ./isolated-sources.nix;
  # Scan owner fixtures separately; the external consumers must still work without tests.
  ownerTestSource = pkgs.lib.fileset.toSource {
    root = abSource;
    fileset = pkgs.lib.fileset.fileFilter (file: file.hasExt "nix") abSource;
  };
  registry = import sources.registry;
  core = registry.core;
  plainPkgs = import pkgs.path {system = pkgs.stdenv.hostPlatform.system;};
  # Constructing any of the contexts (and using system storage) must not
  # require an overlay providing a toolchain resolver.
  args.pkgs = plainPkgs // {toolchains = throw "forced unused toolchains";};
  base = core.mk args;
  composed = registry.forPkgs args;
  repository = import (sources.fixture "repository");
  bound = (registry.withRepository (repository
    // {
      externalPackagesFor = _: throw "forced unused repository packages";
    })).forPkgs
  args;
  collision = core.mk (args // {extensions = [(_: {build = {};})];});

  # Like the external fixtures, system gets core without any registry siblings.
  coreSource = sources.component "core";
  isolatedCore = import coreSource;
  systemSource = sources.component "system";
  system = import systemSource {core = isolatedCore;};
  systemOnly = isolatedCore.mk (args // {extensions = [system.extension];});
  partition = systemOnly.system.storage.disko.mkExt4 {
    size = "8G";
    label = "probe";
    mountpoint = "/";
  };
  coreNames = ["build" "flake" "nixos" "package" "platform" "tasks" "toolchains" "web"];
  namesWith = extra: builtins.sort builtins.lessThan (coreNames ++ extra);
in
  assert builtins.attrNames registry == ["core" "forPkgs" "repo" "runtime" "services" "stack" "system" "withRepository"];
  assert core.dependencies
  == {
    required = [];
    optional = [];
  };
  assert builtins.attrNames base == coreNames;
  assert builtins.attrNames base.build == ["aggregate" "bun" "cargoWorkspace" "crane" "go" "node" "python" "rust" "shell" "staticWeb" "trunk" "web"];
  assert pkgs.lib.isFunction base.build.bun && pkgs.lib.isFunction base.build.bun.webStatic;
  assert builtins.attrNames base.build.node == ["npm"];
  assert builtins.attrNames base.platform == ["db" "target"];
  assert builtins.attrNames base.platform.db == ["bunPostgres" "bunSqlite" "d1" "hyperdrivePostgres"];
  assert builtins.attrNames base.platform.target == ["bunHttp" "cloudflareWorker"];
  assert builtins.attrNames base.web == ["devTools" "release" "static" "tools"];
  assert builtins.attrNames base.web.static == ["compose"];
  assert builtins.attrNames base.web.tools == ["externalizeInlineScript" "validateStaticRoot"];
  assert builtins.attrNames base.package == ["check" "checks" "installBin" "ops" "wire" "withDeps"];
  assert base.nixos.registryModule == core.registryModule;
  assert builtins.attrNames composed == namesWith ["runtime" "services" "system"];
  assert builtins.attrNames bound == namesWith ["repo" "runtime" "services" "system"];
  assert builtins.attrNames bound.repo == ["checks" "packages" "root" "tasks"];
  assert bound.repo.root == repository.root;
  assert !(builtins.tryEval (builtins.attrNames collision)).success;
  assert builtins.functionArgs (import systemSource) == {core = false;};
  assert system.name == "ab-system";
  assert system.dependencies
  == {
    required = ["core"];
    optional = [];
  };
  assert builtins.attrNames systemOnly == namesWith ["system"];
  assert partition.size == "8G";
  assert partition.content.format == "ext4";
  assert partition.content.mountpoint == "/";
    pkgs.runCommand "pvl-component-boundaries-test" {nativeBuildInputs = [pkgs.ripgrep];} ''
      bash ${./audit-component-source.sh} ${coreSource}
      bash ${./audit-component-source.sh} ${systemSource}
      if rg -n --glob '**/tests/**/*.nix' '(\.\./)+(lib|hosts|config|pkgs|overlays|data)(/|$)|/(home|Users)/[^/[:space:]]+/(src|spaces)/' \
        ${ownerTestSource}/{core,runtime,services,repo,stack,system}; then
        exit 1
      else
        test "$?" = 1
      fi
      touch "$out"
    ''
