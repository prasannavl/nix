{
  agent-workspace-linux = {
    kind = "github-release";
    owner = "agent-sh";
    repo = "agent-workspace-linux";
    tagPrefix = "v";
    version = "0.9.1";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-gnu";
        hash = "sha256-j4YIIWOhSTrIYQOED4zDQfhn5iW0VGV4SzUOmGUKYHA=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-gnu";
        hash = "sha256-zXIToT5zwe4PPqITgjwgYdr90ME7aMnBJw/enl2wdDs=";
      };
    };
  };
}
