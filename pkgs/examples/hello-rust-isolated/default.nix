{
  pkgs,
  ab,
}: let
  inherit (pkgs.lib) fileset;
in
  ab.build.rust {
    pkgs = pkgs;
    pname = "hello-rust-isolated";
    version = "0.1.0";
    src = ./.;
    # Keep the checkout path for lock discovery and apps, not for build inputs.
    buildAttrs.src = pkgs.lib.cleanSourceWith {
      # Keep the source basename for Crane's dummy tree.
      name = builtins.baseNameOf (toString ./.);
      src = fileset.toSource {
        root = ./.;
        fileset = fileset.unions (
          [./Cargo.toml ./Cargo.lock ./src]
          ++ map fileset.maybeMissing [./.cargo/config ./.cargo/config.toml]
        );
      };
    };
    meta = {
      description = "Isolated Rust hello world example";
      mainProgram = "hello-rust-isolated";
    };
    extraPassthru = {
      nixosModule = ab.nixos.service {
        # Rebind the package declaration, not the filtered Cargo source.
        sourcePath = ./default.nix;
      };
    };
  }
