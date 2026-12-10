{
  lib,
  support,
  cfg,
}: let
  feedsBySite = lib.groupBy (feed: feed.website) cfg.resolvedFeeds;
  siteTelemetry = cfg.projection.requestTelemetry;
  inventory = name: telemetry: {
    inherit telemetry;
    pageLog = builtins.hasAttr name cfg.pageLogFiles;
    feeds =
      map (feed: builtins.removeAttrs feed ["website"])
      (lib.sort (a: b: [a.name a.collector] < [b.name b.collector]) (feedsBySite.${name} or []));
  };
  requested = lib.genAttrs cfg.requestedPageLogs (_: true);
  loggedSites = lib.filterAttrs (name: site: site.pageLog || requested ? ${name}) cfg.enabledSites;
in {
  resolvedFeeds = lib.mkOption {
    internal = true;
    type = lib.types.listOf lib.types.attrs;
    default = [];
    description = "Credential-free delivery facts from resolved importers and event subscriptions.";
  };
  signalInventory = lib.mkOption {
    type = lib.types.attrs;
    readOnly = true;
    default = lib.mapAttrs inventory siteTelemetry;
    description = "Effective origin telemetry, page-log selection and deliveries attributed by site or exact managed log path.";
  };
  pageSources = lib.mkOption {
    type = lib.types.attrs;
    readOnly = true;
    internal = true;
    default = lib.mapAttrs (_: site:
      {
        inherit (site) origin;
        hostname = support.httpsOriginHost site.origin;
        pageview = true;
      }
      // lib.optionalAttrs ((site.browserPageviews or []) != []) {
        browserRoutes = site.browserPageviews;
      })
    cfg.enabledSites;
    description = "Enabled website producer facts; no resolved log paths or consumer settings.";
  };
  requestedPageLogs = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [];
    internal = true;
    description = "Existing websites whose sanitized page logs are requested by consumers.";
  };
  pageLogFiles = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    internal = true;
    readOnly = true;
    default = lib.mapAttrs (name: _: "${cfg.logDirectory}/${name}.analytics.jsonl") loggedSites;
    description = "Host log paths for enabled websites with manual logging or subscriptions.";
  };
}
