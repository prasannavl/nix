{
  ab,
  pkgs,
  ...
}: {
  imports = [
    ab.system.modules.options
    ./policy/nix.nix
    ab.system.modules.boot
    ab.system.modules.kernel
    ./policy/locale.nix
    ./policy/network.nix
    ab.system.modules.networkWifi
    ab.system.modules.security
    ./policy/sudo.nix
    ./policy/systemd.nix
    ab.system.modules.sysctl.inotify
    ab.system.modules.sysctl.coredump
    ab.system.modules.sysctl.panic
    ab.system.modules.sysctl.sysrq
    ab.system.modules.sysctl.vm
    ab.system.modules.users
    ./policy/hardware.nix
    ab.system.modules.nixLd
    ab.system.modules.neovim
  ];

  programs = {
    bash = {
      enable = true;
      completion.enable = true;
    };
    htop.enable = true;
    mtr.enable = true;
    git.enable = true;
    tmux.enable = true;
  };

  environment.systemPackages = with pkgs; [
    ssh-import-id
    powertop
    pciutils
    usbutils
    ethtool
  ];
}
