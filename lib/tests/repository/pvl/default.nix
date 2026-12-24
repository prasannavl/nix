{
  az,
  pkgs,
  outputs,
  host,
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
    pvl-nixos-core = import ./nixos-core.nix bound;
    pvl-child-flake-parity = import ./child-flake-parity.nix {inherit pkgs az crane;};
    pvl-rust-toolchain-integration = import ./rust-toolchain-integration.nix args;
    pvl-external-packages = assert (import ./external-packages.nix {inherit pkgs az;}).passed;
      pkgs.runCommand "pvl-external-packages-test" {} ''touch "$out"'';
  }
