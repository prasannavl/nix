{
  repoRoot ? null,
  preparedSource ? null,
  specFile,
}: let
  flake = import ../ab/repo/self-flake.nix {inherit repoRoot preparedSource;};
  # The image implementation, target configs and embedded source share one snapshot.
  ab = import "${flake.outPath}/ab";
  installer = import "${flake.outPath}/lib/installer.nix" {
    repoSource = flake.outPath;
  };
in
  ab.system.installer.buildImage {
    inherit flake specFile;
    moduleFor = installer.moduleFor;
  }
