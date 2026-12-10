# Local installation, reader requests and event deliveries have independent lifecycles.
{
  lib,
  websites,
  adapters,
  collectorOptions,
  endpoints,
  resolveWebsiteAttachments,
  resolveImports,
  resolveEvents,
}: {
  adapter,
  servicesPath,
  stackName,
}: {
  config,
  options,
  ...
}: let
  services = lib.getAttrFromPath servicesPath config;
  cfg = services.${adapter};
  supportsEvents = adapters.${adapter} ? eventModule;
  web = services.websites or {};
  stack = config.services.podman-compose.${stackName};
  container = stack.instances.${adapter};
  serviceName =
    if (container.serviceName or null) == null
    then "${stack.servicePrefix}${adapter}"
    else container.serviceName;
  local =
    cfg.localEndpoint
    // {
      inherit (cfg) enable;
      unit = "${serviceName}.service";
    };
  named = endpoints.named adapter cfg.endpoints;
  attachments = resolveWebsiteAttachments {
    inherit adapter;
    sites = web.enabledSites or {};
    inherit (cfg) endpoints;
  };
  readers = resolveImports {
    inherit adapter local;
    imports = cfg.logImports // cfg.attachedLogImports;
    sources = web.pageSources or {};
    logFiles = web.pageLogFiles or {};
    namespace = stackName;
    user = stack.user;
  };
  events = resolveEvents {
    inherit adapter local;
    bindings = cfg.events // cfg.attachedEvents;
    sources = web.pageSources or {};
    eventSources = services.connections.events;
    inherit (cfg) endpoints;
  };
  binding = fields: description:
    lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {options = fields;});
      default = {};
      inherit description;
    };
  readerOption = binding readers.options "Independent private, checkpointed page-log consumers.";
  eventOption = binding events.options "Application event deliveries with optional website attribution.";
  disjoint = direct: attached: lib.intersectLists (builtins.attrNames direct) (builtins.attrNames attached) == [];
in {
  imports = [(websites.connectionsModule {optionPath = servicesPath ++ ["connections"];})];

  options = lib.setAttrByPath servicesPath {
    ${adapter} =
      collectorOptions.localCollector adapter
      // named.options
      // {
        localEndpoint = lib.mkOption {
          type = lib.types.attrs;
          internal = true;
          readOnly = true;
          default = {
            address = cfg.bindAddress;
            port =
              if cfg.enable
              then container.exposedPorts.http.port
              else null;
          };
          description = "Private listener of the local collector.";
        };
        logImports = readerOption;
        attachedLogImports = readerOption // {internal = true;};
        consumerFacts = lib.mkOption {
          type = lib.types.attrs;
          internal = true;
          readOnly = true;
          default = readers.consumerFacts;
          description = "Resolved page-reader state and source facts.";
        };
      }
      // lib.optionalAttrs supportsEvents {
        events = eventOption;
        attachedEvents = eventOption // {internal = true;};
      };
    websites.sites = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {options.bindings.${adapter} = attachments.option;});
    };
  };

  config = lib.mkMerge [
    {
      assertions =
        named.assertions
        ++ attachments.assertions
        ++ readers.assertions
        ++ [
          {
            assertion = disjoint cfg.logImports cfg.attachedLogImports;
            message = "${adapter}: a reader identity cannot be declared directly and by an attachment.";
          }
          {
            assertion = !cfg.enable || !(config.services.${adapter}.enable or false);
            message = "${adapter}: the native and containerized collectors are mutually exclusive.";
          }
        ]
        ++ lib.optionals supportsEvents (events.assertions
          ++ [
            {
              assertion = disjoint cfg.events cfg.attachedEvents;
              message = "${adapter}: an event binding name cannot be declared directly and by an attachment.";
            }
          ]);
      systemd.user = {
        inherit (readers) services paths timers;
        slices = lib.mkIf (readers.services != {}) {
          telemetry = {
            description = "Background product telemetry";
            sliceConfig = {
              CPUWeight = 10;
              IOWeight = 10;
            };
          };
        };
      };
    }
    (lib.setAttrByPath servicesPath ({
        ${adapter} = lib.mkIf (web.active or false) attachments.settings;
        connections =
          {
            pageConsumers = readers.consumerFacts;
            reservedListeners = lib.mkIf cfg.enable [
              {
                listenAddress = cfg.bindAddress;
                inherit (cfg.localEndpoint) port;
              }
            ];
          }
          // lib.optionalAttrs supportsEvents {
            nodePreloads = lib.mapAttrs (_: preload: {${adapter} = preload;}) events.preloads;
          };
      }
      // lib.optionalAttrs (lib.hasAttrByPath (servicesPath ++ ["websites" "requestedPageLogs"]) options) {
        websites = {
          requestedPageLogs = readers.requestedSources;
          resolvedFeeds = readers.pageFeeds ++ lib.optionals supportsEvents events.feeds;
        };
      }))
  ];
}
