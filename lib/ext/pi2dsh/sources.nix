{
  pi2dsh = {
    # npm release. update.sh regenerates runtime/, whose lock pins this release
    # (with DSH peers omitted) and its dependency closure; npmDepsHash covers that lock.
    kind = "npm";
    package = "pi2dsh";
    owner = "weijiafu14";
    repo = "pi2dsh";
    version = "0.28.0-next.1";
    npmDepsHash = "sha256-2FJ1jw0/dytwFWOqO/My3mka1XJ//5kAMUbZPIIlKN8=";
  };
}
