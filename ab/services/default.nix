{core}:
assert core.name == "ab-core"; let
  ai = import ./ai;
  modules = {
    abirdHostAgent = ./abird-host-agent;
    abirdHostAgentNixosAdapter = import ./abird-host-agent/ab-nixos-adapter.nix {
      registryModule = core.registryModule;
    };
    abirdHostAgentPodmanAdapter = ./abird-host-agent/podman.nix;
    abirdHostManager = ./abird-host-manager;
    ai = ./ai/module.nix;
    rolloutHealth = ./support/rollout-health.nix;
  };

  mk = {pkgs}:
    assert builtins.isAttrs pkgs; let
      inherit (pkgs) lib;
      support = import ./support {
        inherit lib;
        paths = core.validationPaths {inherit lib;};
      };
      nginx = import ./nginx {inherit lib;};
      websites = import ./websites {inherit lib nginx support;};
    in {
      abirdHostAgent = {
        module = modules.abirdHostAgent;
        nixosAdapter = modules.abirdHostAgentNixosAdapter;
        podmanAdapter = ./abird-host-agent/podman.nix;
      };
      abirdHostManager.module = modules.abirdHostManager;
      activesync = import ./activesync;
      inherit ai support websites;
      analytics = import ./analytics {inherit lib pkgs support websites;};
      fail2banHelper = {
        module = ./fail2ban-helper/default.nix;
      };
      excalidash = import ./excalidash {inherit pkgs;};
      forgejo = import ./forgejo {inherit pkgs;};
      hostNetworkQos = {
        module = ./host-network-qos/default.nix;
      };
      kache.module = ./kache;
      kanidm = import ./kanidm {
        lib = pkgs.lib;
        inherit pkgs;
      };
      llamaRouter = import ./llama-router {
        lib = pkgs.lib;
        inherit pkgs;
      };
      machineId = {
        module = ./machine-id/default.nix;
      };
      mailDirectory = import ./mail-directory {lib = pkgs.lib;};
      modelReconciler = import ./model-reconciler {
        lib = pkgs.lib;
        inherit pkgs;
      };
      nginx =
        nginx
        // {
          helper = import ./nginx/helper.nix {inherit pkgs;};
          module = ./nginx/module.nix;
          logsModule = import ./nginx/logs.nix;
          websitesModule = import ./nginx/websites.nix;
        };
      observability = import ./observability {inherit lib support;};
      ollama = import ./ollama {
        lib = pkgs.lib;
        inherit pkgs;
      };
      piWeb = import ./pi-web;
      postgres = import ./postgres {inherit pkgs;};
      postgresExtensions =
        (import ./postgres-extensions {inherit pkgs;})
        // {
          release = import ./postgres-extensions/release.nix {inherit pkgs;};
        };
      stalwart = import ./stalwart {inherit pkgs;};
      tailscale = import ./tailscale {lib = pkgs.lib;};
      uauth = {
        module = import ./uauth/module.nix {inherit support;};
        check = assert import ./uauth/tests/module.nix {inherit pkgs support;};
          pkgs.runCommand "abird-uauth-service-test" {} ''touch "$out"'';
      };
      zerobyte = import ./zerobyte {inherit pkgs;};
    };

  extension = {pkgs, ...}: {
    services = mk {pkgs = pkgs;};
  };
in {
  name = "ab-services";
  dependencies = {
    required = ["core"];
    optional = [];
  };

  inherit ai extension mk modules;
}
