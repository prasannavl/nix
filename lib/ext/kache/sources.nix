{
  kache = {
    kind = "github-release";
    owner = "kunobi-ninja";
    repo = "kache";
    tagPrefix = "v";
    version = "2.5.1";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-musl";
        hash = "sha256-r4xPIFveZs9lDv012dkS+dYx46GcvkEIUGABhsudAPE=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-musl";
        hash = "sha256-GD9saQBv43dBvQwt61Z0eBU0n3dgaVJi28pxsbuD3pM=";
      };
    };
  };
}
