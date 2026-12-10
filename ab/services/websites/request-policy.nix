# Origin request telemetry for static sites, collector bindings and aliases.
{
  lib,
  modes,
}: let
  modeType = lib.types.enum modes;
in {
  forSite = {
    requests,
    excludeHosts,
  }: name: site: let
    servingHosts =
      if (site.canonicalOrigin or null) == null
      then site.serverNames
      else [site.telemetrySite];
    hosts = lib.subtractLists excludeHosts servingHosts;
    requested = requests.sites.${name} or (requests.default or "off");
    mode =
      if requested == "off" || hosts == []
      then "off"
      else requested;
  in {
    boundary = "origin";
    inherit mode;
    hosts = lib.optionals (mode != "off") hosts;
    exportsRequestLogs = mode == "logs-and-metrics";
  };
  bindings = {
    selection,
    websites,
    observability,
    additionalHosts ? [],
    additionalRequestsActive ? false,
  }: let
    requestedPeers = lib.filterAttrs (_: instance: instance.observability.requests != null) selection.sites;
    attached = lib.filterAttrs (_: site: site.bindings.vector.requests != null) websites.enabledSites;
  in {
    instanceOption = lib.mkOption {
      type = lib.types.nullOr modeType;
      default = null;
      description = "Origin nginx request telemetry mode. Null inherits the host policy.";
    };
    siteOption = lib.mkOption {
      type = lib.types.nullOr (lib.types.submodule {
        options.mode = lib.mkOption {
          type = modeType;
          default = "metrics";
        };
      });
      default = null;
      description = "Attach operational request telemetry to the existing Vector agent.";
    };
    collectorOptions = {
      requests = lib.mkOption {
        type = lib.types.submodule {
          options = {
            default = lib.mkOption {
              type = modeType;
              default =
                if observability.enable or false
                then "logs-and-metrics"
                else "off";
              description = "Origin request mode for unlisted sites; defaults to full when nginx observability is enabled, otherwise off.";
            };
            sites = lib.mkOption {
              type = lib.types.attrsOf modeType;
              default = {};
              description = "Request mode overrides by enabled website key.";
            };
          };
        };
        default = {};
        description = "Origin request telemetry policy; host defaults and per-site bindings compose.";
      };
      requestsActive = lib.mkOption {
        internal = true;
        readOnly = true;
        type = lib.types.bool;
        default =
          lib.any (t: t.mode != "off") (builtins.attrValues websites.projection.requestTelemetry)
          || additionalRequestsActive
          || (observability.requests.default != "off" && lib.subtractLists (observability.excludeHosts or []) additionalHosts != []);
        description = "Origin needs the shared request collector.";
      };
    };
    siteBindings =
      lib.mapAttrs (_: instance: {
        bindings.vector.requests.mode = instance.observability.requests;
      })
      requestedPeers;
    overrides = lib.mapAttrs (_: site: site.bindings.vector.requests.mode) attached;
    assertions =
      [
        {
          assertion = lib.all (name: websites.enabledSites ? ${name}) (builtins.attrNames observability.requests.sites);
          message = "nginx request policy keys must name enabled websites.";
        }
      ]
      ++ lib.mapAttrsToList (name: instance: {
        assertion = instance.static != null || instance.observability.requests == null;
        message = "Instance ${name}: nginx request telemetry requires a static website.";
      })
      selection.enabled;
  };
}
