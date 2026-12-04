{pkgs}: let
  lib = pkgs.lib;
  source = (import ../sources.nix).kanidm-server;
  mkCli = old: let
    buildPkgs = {
      rustc.version = "1000";
      fetchFromGitHub = args: args;
      rustPlatform.fetchCargoVendor = args: args;
      ${source.cli.package}.overrideAttrs = override: override old;
    };
  in
    import ../cli.nix {
      lib = lib;
      pkgs =
        if source.cli.unstable
        then {unstable = buildPkgs;}
        else buildPkgs;
    };
  old = {
    passthru.retained = true;
    meta = {
      description = "retained metadata";
      knownVulnerabilities = [
        "Kanidm 1.10 has reached end-of-life and is unsupported"
        "CVE-2099-1234"
        "Another security advisory"
      ];
    };
  };
  remaining = ["CVE-2099-1234" "Another security advisory"];
  package = mkCli old;
  noMeta = mkCli {passthru = {};};
  noAdvisories = mkCli {
    passthru = {};
    meta.description = "no advisories";
  };
in
  assert package.meta.knownVulnerabilities == remaining;
  assert package.meta.description == old.meta.description;
  assert package.passthru.retained;
  assert package.passthru.release == source;
  assert package.version == source.version;
  assert package.src.tag == "v${source.version}";
  assert package.src.hash == source.cli.sourceHash;
  assert package.cargoDeps.src == package.src;
  assert package.cargoDeps.name == source.cli.vendorName;
  assert package.cargoDeps.hash == source.cli.cargoHash;
  assert noMeta.meta.knownVulnerabilities == [];
  assert noAdvisories.meta.knownVulnerabilities == [];
  assert noAdvisories.meta.description == "no advisories";
    pkgs.runCommand "kanidm-cli-metadata-test" {} ''
      touch "$out"
    ''
