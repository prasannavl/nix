# Install website options and resolve the selected sites for nginx.
{
  lib,
  resolve,
  requestPolicy,
  schema,
  support,
}: {
  optionPath,
  httpServices ? {},
  uauthInstances ? {},
  serviceMountError ? _: null,
  rendererLogPath ? file: file,
  requests ? {},
  excludeHosts ? [],
}: {config, ...}: let
  cfg = lib.getAttrFromPath optionPath config;
  peerSites = lib.genAttrs cfg.instanceNames (_: true);
  resolved = resolve {
    settings = cfg // {sites = cfg.enabledSites;};
    inherit httpServices uauthInstances serviceMountError;
    pageLogs = lib.mapAttrs (_: rendererLogPath) cfg.pageLogFiles;
  };
  siteTelemetry = lib.mapAttrs (requestPolicy.forSite {inherit requests excludeHosts;}) resolved.projection.hosts;
  signals = import ./signals.nix {inherit lib support cfg;};
in {
  options = lib.setAttrByPath optionPath (schema.options
    // signals
    // {
      enable = lib.mkEnableOption "explicitly configured hosting sites (product instances are enabled individually)";
      instanceNames = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        internal = true;
        default = [];
        description = "Static website names selected by product instances.";
      };
      enabledSites = lib.mkOption {
        type = lib.types.attrs;
        internal = true;
        readOnly = true;
        default = lib.filterAttrs (name: site: (cfg.enable || peerSites ? ${name}) && site.enable) cfg.sites;
        description = "Effective website records for hosting, routes and signal bindings.";
      };
      active = lib.mkOption {
        type = lib.types.bool;
        internal = true;
        readOnly = true;
        default = cfg.enabledSites != {};
        description = "At least one static site is enabled.";
      };
      logDirectory = lib.mkOption {
        type = lib.types.str;
        description = "Directory containing the host-side page request logs.";
      };
      projection = lib.mkOption {
        type = lib.types.attrs;
        internal = true;
        readOnly = true;
        default =
          resolved.projection
          // {
            staticSites = lib.mapAttrs (name: site:
              site
              // {
                telemetryMode = siteTelemetry.${name}.mode;
                telemetryHosts = siteTelemetry.${name}.hosts;
              })
            resolved.projection.staticSites;
            requestTelemetry = siteTelemetry;
          };
        description = "Static sites, proxy routes and runtime settings for the nginx instance.";
      };
      sites = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule {options = schema.siteOptions;});
        default = {};
        description = "Static site composition: origin, root, routes, access and typed service bindings.";
      };
    });

  config.assertions = lib.mkIf (cfg.enable || cfg.active) ([
      {
        assertion = support.isRuntimePath cfg.logDirectory;
        message = "Website logDirectory must be an absolute runtime directory.";
      }
    ]
    ++ resolved.assertions);
}
