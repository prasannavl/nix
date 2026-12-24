{ab, ...}: {
  imports = [
    ./core.nix
    ab.system.modules.desktop.audio
    ab.system.modules.desktop.base
    ./policy/wm.nix
    ab.system.modules.gpg
    ab.system.modules.mdns
  ];

  programs.seahorse.enable = true;
  programs.firefox.enable = true;
}
