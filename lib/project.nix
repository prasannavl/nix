let
  root = ../.;
  treefmtConfig = ../treefmt.toml;
  pinnedAz = (import ./inputs.nix).az;
  projectFor = az:
    az.lib.core.project {
      projectRoot = root;
      treefmtConfig = treefmtConfig;
    };
  standalone = az: final: _prev: {
    nixbot = az.packages.${final.stdenv.hostPlatform.system}.nixbot or (throw "Unsupported Nixbot system");
  };
in {
  inherit standalone;
  inherit (projectFor pinnedAz) packageFor;
  repository = az: {
    inherit root treefmtConfig;
    manifest = import ../pkgs/manifest.nix;
    externalPackagesFor = system: let
      tool = name: az.packages.${system}.${name} or (throw "AZ does not ship ${name} for ${system}");
    in {
      az-agent = tool "az-agent";
      az-cli = tool "az-cli";
      nixbot = tool "nixbot";
    };
    tasks = {
      fmtScript = ../scripts/fmt.sh;
      lintScript = ../scripts/lint.sh;
      enableWorktree = true;
      update = {
        policy = import ./update-policy.nix;
        imageQuery = ./update-images.nix;
      };
    };
  };
  mkFlakeOutputs = package: inputs: let
    az = inputs.az or pinnedAz;
  in
    (projectFor az).mkFlakeOutputs package (
      if inputs.pkgsForSystem or null != null
      then inputs
      else inputs // {overlays = [(standalone az)] ++ inputs.overlays or [];}
    );
}
