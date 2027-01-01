{
  agent-workspace-linux = {
    kind = "github-release";
    owner = "agent-sh";
    repo = "agent-workspace-linux";
    tagPrefix = "v";
    version = "0.8.3";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-gnu";
        hash = "sha256-XKN8xtGUKtsdYGcY3WL5o8MHbYOg9AoxEdca1CGDk+c=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-gnu";
        hash = "sha256-4JRaZvQ33nC0aDmp2P5ykmN8XXN1tmTUbPW1P0bRwQ4=";
      };
    };
  };
}
