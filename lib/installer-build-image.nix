{
  repoRoot ? null,
  preparedSource ? null,
  specFile,
}: let
  flake = (import ./inputs.nix).az.lib.repo.flake.self {inherit repoRoot preparedSource;};
  # The image implementation, target configs and embedded source share one snapshot.
  ab = flake.inputs.az.lib;
  installer = import "${flake.outPath}/lib/installer.nix" {
    inherit ab;
    repoSource = flake.outPath;
  };
in
  ab.system.installer.buildImage {
    inherit flake specFile;
    moduleFor = installer.moduleFor;
  }
