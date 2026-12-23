{
  mcpvault = {
    # npm release. update.sh regenerates runtime/, whose lock pins this release
    # and its dependency closure; npmDepsHash covers that lock.
    kind = "npm";
    package = "@bitbonsai/mcpvault";
    owner = "bitbonsai";
    repo = "mcpvault";
    version = "0.20.0";
    npmDepsHash = "sha256-Rfffy7zodP64KcCSSKZYn0iVxuey593v4Ae7kRmZTx8=";
  };
}
