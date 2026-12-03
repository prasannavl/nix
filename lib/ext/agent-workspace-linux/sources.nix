{
  agent-workspace-linux = {
    kind = "github-release";
    owner = "agent-sh";
    repo = "agent-workspace-linux";
    tagPrefix = "v";
    version = "0.6.6";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-gnu";
        hash = "sha256-lfcgFomTs8DI1PlSXi5cuDORP7MNPbmt2EA+mCyK1ik=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-gnu";
        hash = "sha256-JZron9lQEkQtAJpziEkx0T2HniwhIGFW+05gE2Nxy5U=";
      };
    };
  };
}
