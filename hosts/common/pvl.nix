{
  lib,
  pkgs,
  ...
}: {
  imports = [
    ./all.nix
    ../../lib/incus.nix
    ../../ab/services/ai/module.nix
    ../../ab/system/storage/swap-auto.nix
    ../../lib/profiles/all.nix
    ../../ab/runtime/podman/host.nix
  ];

  services.ai.stack.name = "pvl";

  environment.systemPackages = with pkgs; [
    # Core
    wget
    curl
    bc
    fd
    ripgrep
    jq
    tree
    lazygit
    ranger
    nvtopPackages.full
    sshfs
    lsof
    socat
    dig
    sysstat
    helix

    # GNOME
    gnome-tweaks

    # Media
    vlc
    mpv
    imv
    vimiv-qt
    lollypop
    amberol
    recordbox
    pavucontrol
    alsa-utils
    restic
    btrfs-assistant

    # Wayland
    wl-clipboard-x11
    wl-mirror

    # Graphics
    mesa-demos
    libva-utils
    vulkan-tools

    # Development
    bun
    fish
    gdb
    vim.xxd

    # Diff and review
    delta
    difftastic
    diffx
    oyo

    # Database
    postgresql_18

    # Network
    iw
    iperf3
    cloudflared
    tailscale

    # Monitoring
    nethogs

    # Hardware
    pciutils
    dmidecode
    tpm2-tools
    ddcutil
    powertop
    brightnessctl
    smartmontools
    nvme-cli
    e2fsprogs
    lm_sensors

    # Security
    sbctl
    age
    git-credential-manager
    ente-auth
    openssl

    # Nix tools
    nvd

    # AI
    codex
    codex-wrapper
    github-copilot-cli
    opencode
    qwen-code
    unstable.llama-cpp
    unstable.llama-cpp-rocm
    unstable.llama-cpp-cuda
    unstable.llama-cpp-vulkan
    python314Packages.huggingface-hub
  ];

  programs = {
    seahorse.enable = true;
    tcpdump.enable = true;
    atop.enable = true;
    iftop.enable = true;
    iotop.enable = true;
  };

  # User activation is controlled through the user's D-Bus connection. Do not
  # let switch-to-configuration reload or restart that transport from inside
  # the transaction that is using it.
  systemd.user.services = {
    dbus = {
      reloadIfChanged = lib.mkForce false;
      restartIfChanged = lib.mkForce false;
    };
    dbus-broker = {
      reloadIfChanged = lib.mkForce false;
      restartIfChanged = lib.mkForce false;
    };
  };

  systemd.tmpfiles.rules = lib.mkBefore [
    "d /var/lib/pvl 0755 pvl pvl -"
    "d /var/log/pvl 0755 pvl pvl -"
  ];
}
