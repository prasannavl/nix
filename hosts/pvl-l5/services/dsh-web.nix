{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  package = inputs.unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.deepseek-harness;
  user = "pvl";
  userHome = config.users.users.${user}.home;
  port = 3080;
  tailscale = lib.getExe' config.services.tailscale.package "tailscale";
  publicUrl = "https://${config.networking.hostName}.tailcaaad.ts.net:${toString port}/";
  trustedHosts = [
    config.networking.hostName
    "${config.networking.hostName}.tailcaaad.ts.net"
  ];
in {
  systemd.services.dsh-web = {
    description = "DeepSeek Harness Web UI";
    wantedBy = ["multi-user.target"];
    after = [
      "network-online.target"
      # The profile and plugin links are Home Manager state; a first boot or a
      # changed pin must land before DSH reads the profile.
      "home-manager-pvl.service"
    ];
    wants = ["network-online.target"];

    path = config.users.users.${user}.packages ++ [config.system.path];
    enableDefaultPath = false;

    serviceConfig = {
      Type = "simple";
      User = user;
      WorkingDirectory = userHome;
      Environment = ["HOME=${userHome}"];
      ExecStart =
        "${lib.getExe package} web --no-open --host 127.0.0.1 --port ${toString port} --public-url ${publicUrl}"
        + lib.concatMapStrings (host: " --trusted-host ${host}") trustedHosts;
      Restart = "on-failure";
      RestartSec = 5;
      NoNewPrivileges = true;
    };
  };

  systemd.services.dsh-web-serve = {
    description = "Expose DeepSeek Harness Web UI through Tailscale Serve";
    wantedBy = ["multi-user.target"];
    after = ["tailscaled.service" "dsh-web.service"];
    wants = ["tailscaled.service" "dsh-web.service"];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # tailscaled can be active in NoState. Don't hold up an offline boot.
      ExecStartPre = "${tailscale} wait --timeout=10s";
      ExecStart = "${tailscale} serve --bg --yes --https=${toString port} http://127.0.0.1:${toString port}";
      Restart = "on-failure";
      RestartSec = "30s";
    };
  };
}
