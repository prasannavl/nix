{
  lib,
  backendOptions,
}: {optionPath}: {config, ...}: let
  cfg = lib.getAttrFromPath optionPath config;
  # A published endpoint has one owner; it is not a partial configuration
  # record to be silently merged with another service's transport.
  owned = options: lib.types.uniq (lib.types.submodule {inherit options;});
in {
  # Producers and subscribers can independently install the same connection schema.
  key = "${toString ./connections.nix}:${builtins.toJSON optionPath}";
  options = lib.setAttrByPath optionPath {
    http = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf (owned backendOptions));
      default = {};
      internal = true;
      description = "Owner-published HTTP connection facts, keyed by service and endpoint.";
    };
    reservedListeners = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          listenAddress = lib.mkOption {type = lib.types.str;};
          port = lib.mkOption {type = lib.types.port;};
        };
      });
      default = [];
      internal = true;
      description = "Local listeners claimed by other services sharing this network namespace.";
    };
    events = lib.mkOption {
      type = lib.types.attrsOf (owned {
        protocol = lib.mkOption {type = lib.types.ints.positive;};
        transport = lib.mkOption {type = lib.types.enum ["node-diagnostics"];};
        unit = lib.mkOption {type = lib.types.str;};
        origin = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Canonical HTTPS origin of the event stream; null is service-wide only.";
        };
      });
      default = {};
      internal = true;
      description = "Owner-published product-event producer facts, keyed by service.";
    };
    pageConsumers = lib.mkOption {
      type = lib.types.attrsOf (owned {
        adapter = lib.mkOption {type = lib.types.str;};
        statePath = lib.mkOption {type = lib.types.str;};
        settings = lib.mkOption {type = lib.types.attrs;};
      });
      default = {};
      internal = true;
      description = "Owner-published durable page-reader maintenance facts.";
    };
    nodePreloads = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf (lib.types.uniq lib.types.package));
      default = {};
      internal = true;
      description = "Resolved Node event preloads by producer and integration owner.";
    };
  };
  config.assertions =
    lib.mapAttrsToList (name: _: {
      assertion = (cfg.events.${name}.transport or null) == "node-diagnostics";
      message = "Node event integration ${name}: the declared producer must support Node diagnostics.";
    })
    cfg.nodePreloads;
}
