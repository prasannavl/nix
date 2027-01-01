{
  lib,
  pkgs,
  inputs,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) system;
  antigravity-pkgs = inputs.antigravity.packages.${system};
  llm-agents-pkgs = inputs.llm-agents.packages.${system};
  # 26.11's CrewAI rejects aiosqlite 0.22.1. Keep the split CLI and framework together.
  crewaiEnv = pkgs.unstable.python3.withPackages (ps: [ps.crewai]);
in {
  environment.systemPackages = with pkgs; [
    # Core
    perf

    # GNOME
    gnome-control-center
    gnome-power-manager
    dconf-editor

    # Wayland
    wl-color-picker
    wayscriber
    unstable.wooz
    unstable.chameleos
    showmethekey
    flameshot

    # Media
    cheese
    handbrake-wrapped
    ffmpeg
    catt
    go-chromecast
    gnome-network-displays
    miraclecast
    obs-studio
    shotcut
    kdePackages.kdenlive
    blender
    imv
    euphonica

    # Terminal recording
    asciinema
    asciinema-agg
    figlet
    lolcat
    ascii
    asciigraph

    # Productivity
    google-chrome
    thunderbird
    geary
    obsidian
    libreoffice
    xournalpp
    inkscape
    gimp
    imagemagick
    qbittorrent
    backrest

    # Graphics
    gtk4

    # Development

    # Prefer GNU's cc, c++, and ld when gcc and clang provide the same binaries.
    (lib.hiPrio gcc)
    clang
    gnumake
    go
    gopls
    delve
    # rustup
    cargo
    rustc
    rustPlatform.rustLibSrc
    rustfmt
    clippy
    rust-analyzer
    nodejs
    yarn
    zed-wrapped
    nixd
    alejandra
    shellcheck
    patchelf
    fzf
    zathura
    kitty
    deno
    awscli2
    kubectl
    helm
    opentofu
    k9s

    # Database
    sqlite
    sqlitebrowser
    (pkgs.letos or pkgs.sqlitestudio)
    (pkgs.letos-plugins or pkgs.sqlitestudio-plugins)
    pgsql-tools
    pgadmin4-desktopmode
    nats-server
    natscli
    nkeys
    nsc
    # nats-top

    # Nix tools
    nix-index
    hydra-check
    cachix

    # Containers
    podman-compose
    distrobox
    crun
    runc
    nixos-container

    # Network
    networkmanagerapplet
    opensnitch
    opensnitch-ui

    # Monitoring
    wavemon

    # Input debugging
    xev
    xeyes
    xprop
    xset
    v4l-utils
    evtest
    wev

    # Security
    git-secrets
    git-crypt

    # AI
    jan
    claude-code
    (linkFarm "crewai" {"bin/crewai" = "${crewaiEnv}/bin/crewai";})
    agent-workspace-linux
    tuicr
    # TUI server, native desktop app, and the `hc` core CLI.
    unstable.herdr
    unstable.herdr-core
    unstable.herdr-desktop
    llm-agents-pkgs.chatgpt
    llm-agents-pkgs.claude-desktop

    # Custom packages
    (python3.withPackages (ps: with ps; [pip setuptools virtualenv numpy]))
    (google-cloud-sdk.withExtraComponents (with google-cloud-sdk.components; [
      log-streaming
    ]))
    antigravity-pkgs.default
  ];

  environment.sessionVariables = {
    RUST_SRC_PATH = "${pkgs.rustPlatform.rustLibSrc}";
  };

  fonts = {
    enableDefaultPackages = true;
    packages = with pkgs;
      [
        fira-code
        fira-code-symbols
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-color-emoji
        dejavu_fonts
      ]
      ++ builtins.filter lib.attrsets.isDerivation
      (builtins.attrValues pkgs.nerd-fonts);
  };

  programs = {
    wireshark.enable = true;
    nix-index.enable = true;
  };
}
