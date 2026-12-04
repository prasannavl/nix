{
  description = "Automatic AC and battery power profiles";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = declaredInputs: let
    inputs =
      declaredInputs
      // {
        rustWorkspaceDeps = false;
        systems = ["x86_64-linux" "aarch64-linux"];
      };
  in
    (import ../../../lib/project.nix).mkFlakeOutputs ./. inputs;
}
