{ab, ...}: {
  imports = [
    ./desktop-core.nix
    ab.system.modules.desktop.gdm
    ab.system.modules.desktop.gnome
  ];
}
