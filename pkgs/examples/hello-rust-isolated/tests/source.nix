# Evaluation only. See the isolated Rust derivation source note for the dirty probe.
{projectRoot ? toString ../../../..}: let
  root = /. + projectRoot;
  repo = ../../../..;
  relative = "pkgs/examples/hello-rust-isolated";
  project = root + "/${relative}";
  pins = (builtins.fromJSON (builtins.readFile (repo + "/flake.lock"))).nodes;
  plain = import (builtins.fetchTree pins.nixpkgs.locked) {system = builtins.currentSystem;};
  cranePkgs = plain.extend (final: _: {
    craneLib = import (builtins.fetchTree pins.crane.locked) {pkgs = final;};
  });
  package = pkgs: let
    scope = (import (repo + "/ab/core")).packageScope {
      inherit pkgs;
      projectRoot = root;
    };
  in
    scope.callPackage (project + "/default.nix") {};
  crane = package cranePkgs;
  fallback = package plain;
  observe = drv: let
    source = "${drv.src}";
    lock = builtins.readFile (project + "/Cargo.lock");
    sameFile = file: builtins.readFile (source + "/${file}") == builtins.readFile (project + "/${file}");
    cargoConfigs = [".cargo/config" ".cargo/config.toml"];
    checks = drv.passthru.checks;
  in
    assert builtins.attrNames (builtins.readDir source)
    == (
      if builtins.any (config: builtins.pathExists (project + "/${config}")) cargoConfigs
      then [".cargo"]
      else []
    )
    ++ ["Cargo.lock" "Cargo.toml" "src"];
    assert sameFile "Cargo.toml" && sameFile "Cargo.lock" && sameFile "src/main.rs";
    assert builtins.all (config: !(builtins.pathExists (project + "/${config}")) || sameFile config) cargoConfigs;
    assert !(builtins.pathExists (source + "/.cargo/credentials.toml"));
    assert (drv.rustPlatformLockfile or lock) == lock;
    assert drv.passthru.pkgOps.path == relative;
    assert drv.passthru.nixosModule.__moduleSourcePath == project + "/default.nix";
    assert builtins.attrNames checks == ["build" "fmt" "lint" "test"];
    assert builtins.all (check: "${check.src}" == source) (builtins.attrValues checks); {
      inherit source;
      build = drv.drvPath;
      checks = builtins.mapAttrs (_: check: check.drvPath) checks;
    };
  hasSourceName = src: builtins.match ".*/[a-z0-9]{32}-hello-rust-isolated" "${src}" != null;
in
  assert hasSourceName crane.cargoArtifacts.src && hasSourceName crane.src; {
    crane =
      observe crane
      // {
        deps = crane.cargoArtifacts.drvPath;
        vendor = toString crane.cargoVendorDir;
        lock = toString crane.cargoLock;
      };
    fallback = observe fallback // {vendor = toString fallback.cargoDeps;};
  }
