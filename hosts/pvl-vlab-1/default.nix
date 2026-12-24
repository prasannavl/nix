{ab, ...}: {
  imports = [
    ../common/all.nix
    ../../lib/incus.nix
    ab.runtime.podman.hostModule
    ./incus.nix
    ./packages.nix
    ./firewall.nix
    ./services.nix
    ./users.nix
  ];
}
