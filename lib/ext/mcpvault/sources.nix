{
  mcpvault = {
    # npm release. update.sh regenerates runtime/, whose lock pins this release
    # and its dependency closure; npmDepsHash covers that lock.
    kind = "npm";
    package = "@bitbonsai/mcpvault";
    owner = "bitbonsai";
    repo = "mcpvault";
    version = "0.21.0";
    npmDepsHash = "sha256-S/UnHbN4JmYFGC7kor5QtAakRfdJ9RLbbcBsY9gA+f0=";
  };
}
