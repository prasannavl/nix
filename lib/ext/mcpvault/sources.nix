{
  mcpvault = {
    # npm release. update.sh regenerates runtime/, whose lock pins this release
    # and its dependency closure; npmDepsHash covers that lock.
    kind = "npm";
    package = "@bitbonsai/mcpvault";
    owner = "bitbonsai";
    repo = "mcpvault";
    version = "0.18.9";
    npmDepsHash = "sha256-fsxiojzv5mHGoeAHvbh7oYwn4izSW+Da4SdmFf1KDJI=";
  };
}
