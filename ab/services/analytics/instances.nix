# Product instances subscribe to named destinations. Dataset option declarations
# are independent of the peer graph so the module system can evaluate them first.
{
  lib,
  support,
  adapters,
  options,
}: {
  selection,
  sources,
  localCollectors,
}: let
  inherit (lib) mkOption types;
  inherit (selection) enabled sites apis collectors;
  supported = lib.getAttrs (builtins.attrNames localCollectors) adapters;
  providers = {
    pageviews = supported;
    events = lib.filterAttrs (_: spec: spec ? eventModule) supported;
  };
  datasets = specs: lib.foldl' (fields: spec: fields // spec.options) {} (builtins.attrValues specs);
  fieldsFor = specs: let
    fields = datasets specs;
  in
    if builtins.length (builtins.attrNames specs) <= 1
    then fields
    else
      lib.mapAttrs (_: option:
        if option ? default && option.default == null
        then option
        else
          option
          // {
            type = types.nullOr option.type;
            default = null;
          })
      fields;
  subscriptions = fields: types.attrsOf (types.submodule {options = fields;});
  accepts = name: signal:
    collectors ? ${name}
    && providers.${signal} ? ${collectors.${name}.adapter}
    && (name != "local" || collectors.${name}.endpoint == null);
  validSubscription = signal: name: entry: let
    fields = supported.${collectors.${name}.adapter}.options;
  in
    accepts name signal
    && builtins.all (field:
      if fields ? ${field}
      then fields.${field} ? default || (entry.${field} or null) != null
      else (entry.${field} or null) == null) (builtins.attrNames (datasets providers.${signal}));
  datasetFor = spec: entry:
    lib.mapAttrs (field: option:
      if (entry.${field} or null) == null
      then option.default or null
      else entry.${field})
    spec.options;

  endpointName = name:
    if collectors.${name}.endpoint == null
    then "local"
    else name;
  pagesFor = instance: let
    pages = lib.filterAttrs (validSubscription "pageviews") instance.analytics.pageviews;
    byAdapter = lib.groupBy (name: collectors.${name}.adapter) (builtins.attrNames pages);
  in
    lib.mapAttrs (adapter: names:
      lib.genAttrs names (name:
        datasetFor supported.${adapter} pages.${name}
        // {
          inherit (pages.${name}) interval readerName;
          instance = endpointName name;
        }
        // lib.optionalAttrs (supported.${adapter} ? eventModule) {pageviews = true;}))
    byAdapter;

  siteAtOrigin = lib.groupBy (name: sources.${name}.origin) (builtins.attrNames sources);
  events = lib.concatLists (lib.mapAttrsToList (service: instance: let
    matches = siteAtOrigin.${instance.origin} or [];
    website =
      if builtins.length matches == 1
      then builtins.head matches
      else null;
  in
    lib.mapAttrsToList (name: entry: let
      inherit (collectors.${name}) adapter;
      spec = supported.${adapter};
      dataset = datasetFor spec entry;
      defaults = (spec.eventOriginDefaults or (_: {})) instance.origin;
    in {
      inherit adapter;
      name = "${service}.${name}";
      value =
        dataset
        // lib.filterAttrs (field: _: (dataset.${field} or null) == null) defaults
        // {
          inherit service website;
          inherit (entry) selectors properties;
          instance = endpointName name;
        };
    }) (lib.filterAttrs (validSubscription "events") instance.analytics.events))
  apis);
  eventsByAdapter = lib.groupBy (event: event.adapter) events;
  installation = adapter: spec:
    {
      enable = lib.mkIf (lib.any (c: c.adapter == adapter && c.endpoint == null) (builtins.attrValues collectors)) true;
      endpoints =
        lib.mapAttrs (_: c: c.endpoint)
        (lib.filterAttrs (name: c: c.adapter == adapter && c.endpoint != null && name != "local") collectors);
    }
    // lib.optionalAttrs (spec ? eventModule) {attachedEvents = lib.listToAttrs (eventsByAdapter.${adapter} or []);};
  targetFor = c:
    if c.endpoint != null
    then c.endpoint
    else {inherit (localCollectors.${c.adapter}) address port;};
in {
  options = {
    collector = mkOption {
      type = types.nullOr (types.submodule {
        options = {
          adapter = mkOption {
            type = types.enum (builtins.attrNames supported);
            description = "Analytics collector implementation.";
          };
          endpoint = mkOption {
            type = types.nullOr (types.submodule {
              options = {
                address = mkOption {type = support.privateIPv4Type;};
                port = mkOption {type = types.port;};
              };
            });
            default = null;
            description = "Private IPv4 address and port of an existing remote installation. Omit to run the local collector.";
          };
        };
      });
      default = null;
      description = "Named analytics destination, shared by independently selected producers.";
    };
    analytics = {
      pageviews = mkOption {
        type = subscriptions (fieldsFor providers.pageviews
          // {
            inherit (options.reader) interval;
            inherit (options) readerName;
          });
        default = {};
        description = "Static HTML pageview subscriptions keyed by collector instance, with its dataset settings.";
      };
      events = mkOption {
        type = subscriptions (fieldsFor providers.events // lib.getAttrs ["selectors" "properties"] options.event);
        default = {};
        description = "Product event subscriptions keyed by collector instance, with its dataset and filters.";
      };
    };
  };
  pageBindings = lib.mapAttrs (_: pagesFor) sites;
  collectorSettings = lib.mapAttrs installation supported;
  assertions =
    lib.mapAttrsToList (name: collector: {
      assertion = collector.endpoint == null || name != "local";
      message = "Collector instance ${name}: the endpoint name local is reserved for a local installation.";
    })
    collectors
    ++ [
      {
        assertion = lib.allUnique (map targetFor (builtins.attrValues collectors));
        message = "Collector instances must refer to distinct installations.";
      }
    ]
    ++ lib.concatLists (lib.mapAttrsToList (name: instance:
      [
        {
          assertion = instance.static != null || instance.analytics.pageviews == {};
          message = "Instance ${name}: pageview subscriptions require a static website.";
        }
        {
          assertion = apis ? ${name} || instance.analytics.events == {};
          message = "Instance ${name}: product event subscriptions require an API.";
        }
      ]
      ++ lib.concatMap (signal:
        map (destination: {
          assertion = validSubscription signal destination instance.analytics.${signal}.${destination};
          message =
            if accepts destination signal
            then "Instance ${name}: analytics.${signal}.${destination} requires the dataset settings for ${collectors.${destination}.adapter}."
            else "Instance ${name}: analytics.${signal}.${destination} requires an enabled collector supporting ${signal}.";
        }) (builtins.attrNames instance.analytics.${signal})) ["pageviews" "events"])
    enabled);
}
