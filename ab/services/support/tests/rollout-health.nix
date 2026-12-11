{pkgs}: let
  inherit (pkgs) lib;
  base = import (pkgs.path + "/nixos/lib/eval-config.nix") {
    pkgs = pkgs;
    system = pkgs.stdenv.hostPlatform.system;
    modules = [../rollout-health.nix {system.stateVersion = "26.05";}];
  };
  evaluate = systemd: (base.extendModules {modules = [{systemd = systemd;}];}).config;
  prefix = "abird/fleet/rollout-health/";
  markers = systemd: lib.filter (lib.hasPrefix prefix) (builtins.attrNames (evaluate systemd).environment.etc);
  instance = ''worker@news\x2ddaily'';
  owner.unitConfig.ConditionUser = "publisher";
  ordinary = {
    services.${instance}.overrideStrategy = "asDropin";
    user.services.${instance} = owner;
  };
  units = lib.recursiveUpdate ordinary {
    services = {
      ${instance}.rolloutHealth = "ignore";
      other.rolloutHealth = "advisory";
      plain = {};
      masked = {
        enable = false;
        rolloutHealth = "advisory";
      };
    };
    user.services = {
      ${instance}.rolloutHealth = "advisory";
      other = owner // {rolloutHealth = "ignore";};
      plain.rolloutHealth = "blocking";
      disabled = {
        enable = false;
        rolloutHealth = "ignore";
      };
    };
  };
  config = (evaluate units).systemd;
  original = (evaluate ordinary).systemd;
  rejects = value: !(builtins.tryEval (builtins.deepSeq value true)).success;
in
  assert config.services.plain.rolloutHealth == "blocking" && original.user.services.${instance}.rolloutHealth == "blocking";
  assert markers units
  == map (path: prefix + path) [
    "advisory/system/other.service"
    "advisory/user/publisher/${instance}.service"
    "ignore/system/${instance}.service"
    "ignore/user/publisher/other.service"
  ];
  assert config.units."${instance}.service".text == original.units."${instance}.service".text;
  assert config.user.units."${instance}.service".text == original.user.units."${instance}.service".text;
  assert rejects (markers {services.worker.rolloutHealth = "silent";});
  assert rejects (markers {user.services.worker.rolloutHealth = "advisory";});
  assert lib.all (condition:
    rejects (markers {
      user.services.worker = {
        rolloutHealth = "ignore";
        unitConfig.ConditionUser = condition;
      };
    })) ["../other" "!publisher" "@system" "1000" ["alice" "bob"]];
  assert lib.all (name: rejects (markers {services.${name}.rolloutHealth = "ignore";})) ["*.worker" "worker@" "nested/worker"];
  assert rejects (evaluate {user.timers.worker.rolloutHealth = "ignore";}).systemd.user.timers.worker.rolloutHealth; true
