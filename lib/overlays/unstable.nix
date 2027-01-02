{inputs}: _final: prev: let
  unstable = import inputs.unstable {
    inherit (prev.stdenv.hostPlatform) system;
    inherit (prev) config;
  };
in {
  unstable = unstable;

  # containers
  inherit (unstable) crun;
  inherit (unstable) incus;
  inherit (unstable) incus-lts;
  inherit (unstable) lxc;
  inherit (unstable) lxcfs;

  # sway
  inherit (unstable) swayidle;
  inherit (unstable) swaylock;

  # ai tools
  inherit (unstable) codex;
  inherit (unstable) claude-code;
  inherit (unstable) github-copilot-cli;
  inherit (unstable) jan;

  # web tooling
  inherit (unstable) bun;

  # apps
  inherit (unstable) vscode;
  inherit (unstable) keyd;
}
