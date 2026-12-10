{
  lib,
  pkgs,
  name,
  adapter,
  interval,
  namespace,
  pythonPath,
  user,
  script,
  settings,
  keyFile ? null,
  after ? [],
}: let
  unitName = "${namespace}-${adapter}-import-${name}";
  statePath = "${namespace}/${adapter}/${name}";
  configFile = pkgs.writeText "${unitName}.json" (builtins.toJSON (settings // {background = true;}));
in {
  inherit unitName;
  fact = {inherit adapter statePath settings;};
  service = {
    description = "Deliver website telemetry to ${adapter} (${name})";
    after = after;
    unitConfig = {
      ConditionUser = user;
      # Coalescing and failure cooldown are owned by the reader.
      StartLimitIntervalSec = 0;
    };
    environment.PYTHONPATH = toString pythonPath;
    serviceConfig = {
      Type = "oneshot";
      Slice = "telemetry.slice";
      Nice = 10;
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 7;
      # May wait for pressure or a safely retryable collector failure.
      TimeoutStartSec = "infinity";
      StateDirectory = statePath;
      StateDirectoryMode = "0700";
      UMask = "0077";
      LoadCredential = lib.optional (keyFile != null) "api-key:${keyFile}";
      ExecStart = lib.escapeShellArgs ([
          "${pkgs.python3}/bin/python3"
          "${script}"
          "--config"
          "${configFile}"
          "--state"
          "%S/${statePath}"
        ]
        ++ lib.optionals (keyFile != null) ["--key-file" "%d/api-key"]);
      NoNewPrivileges = true;
    };
  };
  path = {
    description = "Wake ${adapter} telemetry reader on new records (${name})";
    wantedBy = ["paths.target"];
    unitConfig.ConditionUser = user;
    pathConfig = {
      PathModified = settings.logFile;
      Unit = "${unitName}.service";
      TriggerLimitIntervalSec = 0;
    };
  };
  timer = {
    description = "Recover ${adapter} telemetry reader (${name})";
    wantedBy = ["timers.target"];
    unitConfig.ConditionUser = user;
    timerConfig = {
      OnStartupSec = "1m";
      OnUnitInactiveSec = interval;
      Unit = "${unitName}.service";
    };
  };
}
