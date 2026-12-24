{ab, ...}: {
  imports = [
    ./desktop-gnome-minimal.nix
    ab.system.modules.desktop.gdmRdp
    ab.system.modules.desktop.flatpak
    ab.system.modules.desktop.printing
  ];
}
