{
  stalwart-cli = {
    kind = "github-release";
    owner = "stalwartlabs";
    repo = "cli";
    tagPrefix = "v";
    version = "2.0.2";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-musl";
        hash = "sha256-cQJ+5yBQhbuImUZo+6AYhm3gYgpBha51jvJe9AXWlNU=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-musl";
        hash = "sha256-ZrkSnTYog5aTSlKWtJxZUoDpHdHTIxAPIF4mvCH79Rw=";
      };
      x86_64-darwin = {
        target = "x86_64-apple-darwin";
        hash = "sha256-XC4Z85YaWSAwcN9/gfpa+GuBjW4N/x8yI+rcJtO/40o=";
      };
      aarch64-darwin = {
        target = "aarch64-apple-darwin";
        hash = "sha256-WRKtG5zvYbbcBriaw+EgnvpjHmpO490RdVad8JsyH5E=";
      };
    };
  };
}
