{
  stalwart-server = {
    kind = "github-tags";
    owner = "stalwartlabs";
    repo = "stalwart";
    tagPrefix = "v";
    version = "0.16.11";
    rev = "v0.16.11";
    upstreamCommit = "0b520b6334379ac64d2d95a37f53e209c89e9577";
    srcHash = "sha256-0A8IjetGV4h4qdpm44eZb0sNQ4abulb2+VUAeYWItT0=";
    cargoHash = "sha256-tgFeIgdetQa1ys9YUBDKKFoxMr2DZ1iJzdM4SOI2zYE=";
    imageDigest = "sha256:5ed90ea664cca8eb0058927b8c528abcb9c2c9990e73ccfd3218606555618082";
    imageHash = "sha256-gWBtmPLkrgJTS49Sp5eSzfZYegDFgLLL4KT1s7J7IqY=";
  };
  # Report newer tags, but pin each compatibility target by hand under a new key.
  stalwart-upstream-0_16_27 = {
    kind = "registry-tags";
    registry = "registry-1.docker.io";
    repository = "stalwartlabs/stalwart";
    tagPrefix = "v";
    version = "0.16.27";
    imageDigest = "sha256:c429b311c93db5606598abc1c68225a85a6953183848ae01bee9c6a98885836c";
  };
}
