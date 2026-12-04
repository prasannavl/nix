{
  kanidm-server = {
    kind = "registry-tags";
    registry = "registry-1.docker.io";
    repository = "kanidm/server";
    # Level 14 databases must go through 1.11.2 before starting 1.12.2.
    version = "1.12.2";
    cli = {
      package = "kanidm_1_12";
      # Match locked nixpkgs' cargoDepsName to reuse the identical CLI build.
      vendorName = "kanidm";
      unstable = true;
      rustVersion = "1.99";
      sourceHash = "sha256-VzK2ucKyZIxuMur3uNvAXgDWYVLqkfbi7VftrDAqD3Y=";
      cargoHash = "sha256-gd+lUaV7ree5AenpBS5HjkqEEnN7NTFlXLDN82YAl+g=";
    };
    upstreamCommit = "dc87d9a14a3ebbf041240b9d908b877d789bd59e";
    imageDigest = "sha256:555618fc71aa5cbbacf0041136f8a5430615ee215d677386594726abcc18dbf0";
    imageHash = "sha256-Acw9EETDG9+lO+Y1Mvt0Ybqxo59OoRHthz+JYlt0nA0=";
  };
}
