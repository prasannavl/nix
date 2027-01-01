inputs @ {az, ...}: let
  ab = az.lib;
  config = import ../config {inherit ab;};
  inventory = import ../hosts/nixbot.nix;
  profile = name: module: {inherit name module;};
  hostInputs = {
    nixpkgs = "nixpkgs";
    homeManager = "home-manager";
    agenix = "agenix";
    disko = "disko";
    vscodeExt = "vscode-ext";
    antigravity = "antigravity";
    p7Borders = "p7-borders";
    p7Cmds = "p7-cmds";
    noctalia = "noctalia";
    treefmtNix = "treefmt-nix";
    voxtype = "voxtype";
    whisrs = "whisrs";
    vocalinux = "vocalinux";
    dotlink = "dotlink";
  };
in
  ab.mkFlake {
    inherit inputs;
    moduleSystem = "x86_64-linux";
    repository = (import ./project.nix).repository az;
    overlays = import ./overlays;
    devShells = {
      pkgs,
      system,
      tasks,
      packageSet,
    }:
      import ./dev-shells.nix {
        inherit ab pkgs;
        inherit (tasks) worktree;
        agenix = inputs.agenix.packages.${system}.default;
        childPackages = packageSet;
      };
    checks = args:
      import ./repo-checks.nix (args
        // {
          inherit az inventory;
          inherit (inputs) crane;
          fleet = inputs.self.az;
          repositoryConfig = config;
        });
    extendedChecks = args: import ./extended-checks.nix (args // {inherit ab;});
    fleet = {
      inherit config inventory;
      hosts = import ../hosts;
      images = import ./images.nix {
        inherit ab;
        repoSource = inputs.self.outPath;
      };
      profiles = {
        vm = profile "vm" ./profiles/vm.nix;
        incusLxc = profile "incus-lxc" ./profiles/incus-lxc.nix;
        incusVm = profile "incus-vm" ./profiles/incus-vm.nix;
      };
      inputSets = {
        default = hostInputs // {llmAgents = "llm-agents";};
        next = builtins.mapAttrs (_: input: "${input}-next") hostInputs;
      };
    };
  }
