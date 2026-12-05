{...}: {
  imports = [
    ./ai.nix
    ./dotlink.nix
    ./kache.nix
    ./llama-router.nix
    ./ollama.nix
    ./openwebui.nix
    ./pi-web.nix
  ];

  services.auto-power-profile.enable = true;

  services.podman-compose.pvl = {
    backend = "compose";
    user = "pvl";
    stackDir = "/var/lib/pvl/compose";
    servicePrefix = "pvl-";
  };
}
