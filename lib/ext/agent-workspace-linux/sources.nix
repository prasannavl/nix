{
  agent-workspace-linux = {
    kind = "github-release";
    owner = "agent-sh";
    repo = "agent-workspace-linux";
    tagPrefix = "v";
    version = "0.8.0";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-gnu";
        hash = "sha256-2fWglgIbuUmBL/Qudv4+GCbBh4hGpk/MXxPOZbeItpI=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-gnu";
        hash = "sha256-O/xcuaqWGy4+71g7npuHTG16s6/OoEXhWxpH2AJNjU4=";
      };
    };
  };
}
