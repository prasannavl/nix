{
  lib,
  support,
}: let
  eventName = "[a-z][a-z0-9_-]*([.][a-z][a-z0-9_-]*)*";
  collectorInstance = lib.mkOption {
    type = lib.types.str;
    default = "local";
    description = "Named collector endpoint; local selects the separately enabled local service.";
  };
in {
  inherit collectorInstance;
  localCollector = name: {
    enable = lib.mkEnableOption name;
    bindAddress = lib.mkOption {
      type = support.privateIPv4Type;
      default = "127.0.0.1";
      description = "Private IPv4 address for the local collector's HTTP listener.";
    };
  };

  retention = {
    rotateBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 16 * 1024 * 1024;
      description = "Rotate daily or when a managed log exceeds this byte threshold.";
    };
    retainDays = lib.mkOption {
      type = lib.types.ints.positive;
      default = 7;
      description = "Age target for pruning closed rotations. Durable logs also require every consumer's acknowledgement.";
    };
    minFreeBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 512 * 1024 * 1024;
      description = "Minimum free filesystem space before pausing new product telemetry.";
    };
    maxBytes = lib.mkOption {
      type = lib.types.ints.positive;
      default = 512 * 1024 * 1024;
      description = "Per-log-family storage budget. Prune acknowledged rotations first and retain unread data.";
    };
  };

  reader = {
    website = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[a-z][a-z0-9-]*");
      default = null;
      description = "Enabled native website whose sanitized page log to request; alternative to logFile.";
    };
    logFile = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "/[A-Za-z0-9_./-]+");
      default = null;
      description = "Standalone host path to a private page log with rename/reopen rotation; alternative to website.";
    };
    interval = lib.mkOption {
      type = lib.types.strMatching "[1-9][0-9]{0,6}(s|min|m|h|d|w)";
      default = "15m";
      description = "Recovery interval for the event-driven reader (not its delivery latency).";
    };
  };
  event = {
    service = lib.mkOption {
      type = lib.types.str;
      description = "Declared application event producer.";
    };
    website = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional website attribution; requires the same canonical producer origin.";
    };
    instance = collectorInstance;
    selectors = lib.mkOption {
      type = lib.types.listOf (lib.types.strMatching "([*]|${eventName}([.][*])?)");
      default = [];
      description = "Exact names or dotted-prefix globs; empty selects all.";
    };
    properties = lib.mkOption {
      type = lib.types.listOf (lib.types.strMatching "[a-z][a-z0-9_-]{0,49}");
      default = [];
      description = "Explicitly permitted scalar event properties.";
    };
  };
  readerName = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = "Optional existing reader identity whose checkpoint should be preserved.";
  };
}
