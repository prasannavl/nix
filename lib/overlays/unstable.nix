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
  # 26.05: obsidian.desktop / md.Obsidian ≠ app ID md.obsidian.Obsidian.
  # Unstable: matching desktop entry + WM class.
  # Keep electron_43 (upstream installer major); retest when slot moves past 43.
  # 44.11.5+ / 45.4.0+: Obsidian 1.15.1 vault crash (`reading 'origin'`).
  # nixos/nixpkgs#594743
  inherit (unstable) obsidian;
}
