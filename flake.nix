{
  description = "NixOS Config";

  inputs = {
    az.url = "github:abird-ai/az";
    systems.url = "github:nix-systems/default";

    flake-utils = {
      url = "github:numtide/flake-utils";
      inputs.systems.follows = "systems";
    };

    # Nixpkgs channels.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    # Inputs that follow the selected host profile.
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    vscode-ext = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    antigravity = {
      url = "github:jacopone/antigravity-nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };
    p7-borders = {
      url = "github:prasannavl/p7-borders-shell-extension";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    p7-cmds = {
      url = "github:prasannavl/p7-cmds-shell-extension";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    noctalia = {
      url = "github:noctalia-dev/noctalia-shell?ref=legacy-v4";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        noctalia-qs = {
          url = "github:noctalia-dev/noctalia-qs";
          inputs = {
            systems.follows = "systems";
            treefmt-nix = {
              follows = "treefmt-nix";
              inputs.nixpkgs.follows = "nixpkgs";
            };
          };
        };
      };
    };

    # Root package/tooling inputs.
    nixos-hardware = {
      url = "github:nixos/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.systems.follows = "systems";
    };
    nix-alien = {
      url = "github:thiagokokada/nix-alien";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    crane.url = "github:ipetkov/crane/v0.24.0";
    go-overlay = {
      url = "github:purpleclay/go-overlay";
      flake = false;
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    voxtype = {
      url = "github:peteonrails/voxtype/v1.2.2";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };
    whisrs = {
      url = "github:y0sif/whisrs/v0.2.1";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };
    vocalinux = {
      url = "github:VocaHQ/vocalinux/v0.18.6";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dotlink = {
      url = "github:abird-ai/dotlink/v0.17.9";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        crane.follows = "crane";
      };
    };

    # Host-only 26.11 set. Leave root outputs and child flakes on 26.05.
    nixpkgs-next.url = "github:nixos/nixpkgs/nixos-26.11";
    home-manager-next = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    agenix-next = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    disko-next = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    vscode-ext-next = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    antigravity-next = {
      url = "github:jacopone/antigravity-nix";
      inputs = {
        nixpkgs.follows = "nixpkgs-next";
        flake-utils.follows = "flake-utils";
      };
    };
    p7-borders-next = {
      url = "github:prasannavl/p7-borders-shell-extension";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    p7-cmds-next = {
      url = "github:prasannavl/p7-cmds-shell-extension";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    noctalia-next = {
      url = "github:noctalia-dev/noctalia-shell?ref=legacy-v4";
      inputs = {
        nixpkgs.follows = "nixpkgs-next";
        noctalia-qs = {
          url = "github:noctalia-dev/noctalia-qs";
          inputs = {
            systems.follows = "systems";
            treefmt-nix.follows = "treefmt-nix-next";
          };
        };
      };
    };
    treefmt-nix-next = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    voxtype-next = {
      url = "github:peteonrails/voxtype/v1.2.2";
      inputs.nixpkgs.follows = "nixpkgs-next";
      inputs.flake-utils.follows = "flake-utils";
    };
    whisrs-next = {
      url = "github:y0sif/whisrs/v0.2.1";
      inputs.nixpkgs.follows = "nixpkgs-next";
      inputs.flake-utils.follows = "flake-utils";
    };
    vocalinux-next = {
      url = "github:VocaHQ/vocalinux/v0.18.6";
      inputs.nixpkgs.follows = "nixpkgs-next";
    };
    dotlink-next = {
      url = "github:abird-ai/dotlink/v0.17.9";
      inputs = {
        nixpkgs.follows = "nixpkgs-next";
        crane.follows = "crane";
      };
    };
  };

  outputs = inputs: import ./lib/root.nix inputs;
}
