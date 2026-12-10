{
  lib,
  support,
}: {
  exporter,
  logPath,
  boundary,
  user,
  group,
}: let
  safeAccount = name: builtins.match "[A-Za-z_][A-Za-z0-9_-]*" name != null;
in {
  # This is NixOS config, not a pure eager constructor. Keep validation in
  # assertions so mkIf/mkMerge can discover definitions before reading config.
  assertions = [
    {
      assertion =
        support.isRuntimePath logPath
        && builtins.elem boundary ["ingress" "origin"]
        && safeAccount user
        && safeAccount group;
      message = "nginx telemetry requires a canonical runtime log path, known boundary and safe account names.";
    }
  ];
  services = {
    prometheus.exporters.nginx = exporter;
    vector-agent = {
      enable = true;
      # A fleet agent may have a separately configured local identity.
      user = lib.mkOptionDefault user;
      group = lib.mkOptionDefault group;
      nginxExporter = {inherit (exporter) enable listenAddress port;};
      nginxRequests = {
        enable = true;
        inherit logPath boundary;
      };
    };
  };
  systemd.tmpfiles.rules = ["f ${logPath} 0640 ${user} ${group} -"];
}
