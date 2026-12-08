{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.auto-power-profile;
  project = import ../../../lib/project.nix;
  earlyUnits = ["dbus.service" "upower.service"];
in {
  options.services.auto-power-profile = {
    enable = lib.mkEnableOption "switching power profiles on observed AC/battery transitions";
    package = lib.mkOption {
      type = lib.types.package;
      default = project.packageFor {
        pkgs = pkgs;
        packageFile = ./default.nix;
      };
      defaultText = lib.literalMD "The repository's `auto-power-profile` package for the target system.";
      description = "The auto-power-profile package to run.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.upower.enable && config.services.power-profiles-daemon.enable;
        message = "services.auto-power-profile requires services.upower and services.power-profiles-daemon to be enabled.";
      }
    ];

    systemd.services.auto-power-profile = {
      description = "Switch power profiles on AC/battery transitions";
      wantedBy = ["multi-user.target"];
      # PPD starts after multi-user.target; ordering after it cycles.
      wants = earlyUnits ++ ["power-profiles-daemon.service"];
      after = earlyUnits;

      serviceConfig = {
        ExecStart = lib.getExe cfg.package;
        Restart = "on-failure";
        RestartSec = "5s";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectSystem = "strict";
        ProtectHome = true;
        RestrictAddressFamilies = ["AF_UNIX"];
      };
    };
  };
}
