# Managed page logs and optional request telemetry for a Podman nginx instance.
{
  stackName,
  boundary,
  logDirectory,
  runtime,
  servicesPath ? ["services" stackName],
  pageLogs ? {},
  consumers ? {},
}: {
  ab,
  config,
  lib,
  pkgs,
  ...
}: let
  settings = lib.getAttrFromPath servicesPath config;
  retention = settings.nginxLogs;
  telemetry = settings.observability.nginx;
  observe = telemetry.requestsActive or telemetry.enable;
  nginx = ab.services.nginx;
  listener =
    lib.findFirst (port: port.name == "http")
    (throw "nginx log telemetry for ${runtime.name} requires an exposed http port.")
    runtime.ports;
  user = runtime.user;
  group = config.users.users.${user}.group;
  logPath = "${logDirectory}/${nginx.requestTelemetryLogName}";
  logs =
    lib.mapAttrs' (name: path:
      lib.nameValuePair "page-${name}" {
        path = path;
        durable = true;
        pauseFile = "${builtins.dirOf path}/.${builtins.baseNameOf path}.telemetry-paused";
      })
    pageLogs
    // lib.optionalAttrs observe {
      request-telemetry = {
        path = logPath;
        durable = false;
      };
    };
  metricsDirectory = "/var/lib/${stackName}-website-metrics";
in {
  imports = [ab.services.observability.vectorAgent.module];
  options = lib.setAttrByPath servicesPath {
    observability.nginx = {
      enable = lib.mkEnableOption "nginx request observability via the shared Vector agent";
      excludeHosts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Configured vhost names excluded from operational request telemetry.";
      };
    };
    nginxLogs =
      ab.services.analytics.options.retention
      // {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Maintain managed page and telemetry logs when any logs or consumers are configured.";
        };
      };
  };
  config = lib.mkMerge [
    (lib.mkIf observe (lib.mkMerge [
      (ab.services.observability.nginxAgent {
        inherit boundary logPath user group;
        exporter = nginx.nginxExporterConfig {httpPort = listener.port;};
      })
      {services.vector-agent.enableSelfMetrics = lib.mkDefault true;}
    ]))
    (lib.mkIf (retention.enable && (logs != {} || consumers != {})) (lib.mkMerge [
      (ab.services.analytics.maintenance {
        namespace = stackName;
        inherit user group logs consumers metricsDirectory;
        inherit (retention) rotateBytes retainDays maxBytes minFreeBytes;
        reopen = [
          "${nginx.helper}/bin/nginx-helper"
          "reopen-logs"
          "--runtime-user"
          user
          "--runtime-uid"
          (toString runtime.resources.identity.uid)
          "--service-unit"
          runtime.units.primary
          "--compose-working-dir"
          runtime.workingDir
          "--compose-service"
          "nginx"
        ];
        reclaim = ["${pkgs.podman}/bin/podman" "unshare" "${pkgs.coreutils}/bin/chown" "-h" "0:0" "--"];
      })
      (lib.mkIf config.services.vector-agent.enable {
        services.vector-agent.enableNodeMetrics = lib.mkDefault true;
      })
      (lib.mkIf (config.services.vector-agent.enable && config.services.vector-agent.enableNodeMetrics) {
        services.prometheus.exporters.node.extraFlags = ["--collector.textfile.directory=${metricsDirectory}"];
      })
    ]))
  ];
}
