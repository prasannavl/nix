let
  dockerHub = name: [
    "registry-1.docker.io/library/${name}"
    "docker.io/library/${name}"
  ];
  immichRelease = {
    repository = "immich-app/immich";
    stripPrefix = "";
  };
in {
  sourceRoots = {
    external = "lib/ext";
    packages = "pkgs/ext";
  };
  childFlakes = {
    root = "pkgs";
    binder = "lib/project.nix";
    inputs = {
      nixpkgs = {
        repository = "nixos/nixpkgs";
        required = true;
        refPattern = ''nixos-[0-9]{2}\.(05|11)'';
        refDescription = "NixOS release branch";
      };
      flake-utils.required = true;
      crane = {
        repository = "ipetkov/crane";
        required = false;
        refPattern = ''v[0-9]+\.[0-9]+\.[0-9]+'';
        refDescription = "version tag (vX.Y.Z)";
      };
    };
  };
  images = {
    sharedRoot = "ab/services";
    sameMajor = dockerHub "postgres";
    evenMinorStable = dockerHub "nginx";
    releaseTags = {
      "ghcr.io/immich-app/immich-server" = immichRelease;
      "ghcr.io/immich-app/immich-machine-learning" = immichRelease;
      "docker.stirlingpdf.com/stirlingtools/stirling-pdf" = {
        repository = "Stirling-Tools/Stirling-PDF";
        stripPrefix = "v";
      };
    };
  };
}
