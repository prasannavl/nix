# One scheduled maintenance job, no request-path work or additional daemon.
{
  lib,
  pkgs,
  support,
  readerRuntime,
  retention,
}: {
  namespace ? readerRuntime.defaultNamespace,
  name ?
    if namespace == readerRuntime.defaultNamespace
    then "website-log-maintenance"
    else "${namespace}-website-log-maintenance",
  user,
  group,
  logs,
  consumers,
  metricsDirectory,
  reopen,
  reclaim ? [],
  rotateBytes ? retention.rotateBytes.default,
  retainDays ? retention.retainDays.default,
  maxBytes ? retention.maxBytes.default,
  minFreeBytes ? retention.minFreeBytes.default,
}: let
  safeName = value: builtins.match "[a-zA-Z0-9][a-zA-Z0-9_.-]*" value != null;
  safeAccount = value: builtins.match "[a-z_][a-z0-9_-]*" value != null;
  paths = map (log: log.path) (builtins.attrValues logs);
  overlaps = path: other: lib.hasPrefix "${path}." other;
  statePath = "${namespace}/${name}";
  ownedStatePath = path: let
    parts = lib.splitString "/" path;
  in
    builtins.length parts == 3 && builtins.head parts == namespace && builtins.all safeName (builtins.tail parts);
  rotation = family: log:
    log
    // {
      rotateConfig = pkgs.writeText "${name}-${family}.logrotate" ''
        "${log.path}" {
          daily
          maxsize ${toString rotateBytes}
          rotate -1
          nocompress
          dateext
          dateformat .%Y%m%d%H%M%S
          missingok
          notifempty
          create 0640 ${user} ${group}
        }
      '';
    };
  settings = pkgs.writeText "${name}.json" (builtins.toJSON {
    inherit consumers reopen reclaim maxBytes minFreeBytes;
    logs = lib.mapAttrs rotation logs;
    logrotate = lib.getExe pkgs.logrotate;
    retainSeconds = retainDays * 86400;
  });
in
  assert readerRuntime.checkNamespace namespace; {
    assertions = [
      {
        assertion =
          safeName name
          && safeAccount user
          && safeAccount group
          && support.isRuntimePath metricsDirectory
          && builtins.all safeName (builtins.attrNames logs ++ builtins.attrNames consumers)
          && builtins.all (
            log:
              support.isRuntimePath log.path
              && builtins.isBool log.durable
              && (!(log ? pauseFile) || (log.durable && log.pauseFile == "${builtins.dirOf log.path}/.${builtins.baseNameOf log.path}.telemetry-paused"))
          ) (builtins.attrValues logs)
          && lib.allUnique paths
          && builtins.all (path: builtins.all (other: !(overlaps path other)) paths) paths
          && builtins.all (
            fact:
              support.isRuntimePath fact.settings.logFile
              && builtins.all (path: !(overlaps path fact.settings.logFile)) paths
              && ownedStatePath fact.statePath
          ) (builtins.attrValues consumers);
        message = "Website log maintenance requires safe names, distinct runtime paths and resolved consumer state facts.";
      }
      {
        assertion = rotateBytes > 0 && maxBytes >= rotateBytes && retainDays > 0 && (logs == {} || reopen != []);
        message = "Website log maintenance requires a positive retention policy, a budget at least one rotation, and a reopen command for managed logs.";
      }
    ];
    systemd = {
      user = {
        services.${name} = {
          description = "Rotate website logs and retain unread analytics";
          unitConfig.ConditionUser = user;
          environment.PYTHONPATH = toString readerRuntime.pythonPath;
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = statePath;
            StateDirectoryMode = "0700";
            UMask = "0077";
            TimeoutStartSec = "2min";
            # The stack's own rootless Podman reopen/ownership helper may need
            # its normal user-namespace setup; do not run this as host root.
            ExecStart = lib.escapeShellArgs ([
                "${pkgs.python3}/bin/python3"
                "${./maintenance.py}"
                "--config"
                settings
                "--state"
                "%S/${statePath}"
                "--state-root"
                "%S"
                "--metrics"
                "${metricsDirectory}/${name}.prom"
              ]
              ++ lib.optionals (namespace != readerRuntime.defaultNamespace || name != "website-log-maintenance") ["--maintenance-name" name]);
          };
        };
        timers.${name} = {
          description = "Maintain website logs and consumer health";
          wantedBy = ["timers.target"];
          unitConfig.ConditionUser = user;
          timerConfig = {
            OnStartupSec = "2m";
            OnUnitInactiveSec = "1m";
            Unit = "${name}.service";
          };
        };
      };
      tmpfiles.rules = ["d ${metricsDirectory} 0755 ${user} ${group} -"];
    };
  }
