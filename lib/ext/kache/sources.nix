{
  kache = {
    kind = "github-release";
    owner = "kunobi-ninja";
    repo = "kache";
    tagPrefix = "v";
    version = "2.6.1";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-musl";
        hash = "sha256-OnYyNXt+qm9HC9btFXyrkr6BaBxWmZ1alm1yHDkKngM=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-musl";
        hash = "sha256-fKPrhksq5hpy1O4QZ8USAC13OAMAsUNg072LlCqeY70=";
      };
    };
  };
}
