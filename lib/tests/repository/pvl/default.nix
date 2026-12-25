{
  az,
  pkgs,
  outputs,
  host,
  fleet,
  inventory,
  repositoryConfig,
  crane,
}: let
  bound = {
    inherit pkgs;
    inherit (host) ab;
  };
  args = {
    inherit pkgs;
    ab = az.lib;
  };
in
  import ./flake-isolated.nix {inherit pkgs outputs;}
  // import ./postgres-extensions.nix bound
  // import ./secrets.nix {inherit pkgs;}
  // import ./nix-cache-policy.nix {inherit pkgs az repositoryConfig;}
  // import ./pi-web.nix bound
  // {
    pvl-az-bindings = let
      resolve = machine: name:
        (builtins.head (fleet.serviceBindingsFor {
          host = machine;
          services = [name];
        })).binding.resource;
      x2 = resolve "pvl-x2";
      tunnels =
        builtins.filter (pkgs.lib.hasPrefix "cloudflared-tunnel-")
        (builtins.attrNames fleet.serviceResourcesByHost.pvl-x2);
    in
      assert inventory.config.projectionBranch == "master";
      assert x2 "pdf" == x2 "stirling-pdf";
      assert x2 "prism-rocm" == x2 "llama-prism-rocm";
      assert resolve "pvl-a1" "prism-nvidia" == resolve "pvl-a1" "llama-prism-nvidia";
      assert tunnels != [] && builtins.all (name: x2 (pkgs.lib.removePrefix "cloudflared-" name) == x2 name) tunnels;
        pkgs.runCommand "pvl-az-bindings" {} ''touch "$out"'';
    pvl-nixos-core = import ./nixos-core.nix bound;
    pvl-child-flake-parity = import ./child-flake-parity.nix {inherit pkgs az crane;};
    pvl-rust-toolchain-integration = import ./rust-toolchain-integration.nix args;
    pvl-external-packages = assert (import ./external-packages.nix {inherit pkgs az;}).passed;
      pkgs.runCommand "pvl-external-packages-test" {} ''touch "$out"'';
  }
