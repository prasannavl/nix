{
  lib,
  support,
  collectorModule,
}: let
  hostname = "[A-Za-z0-9][A-Za-z0-9.-]*";
  canonicalHostname = source: source.hostname;
  runtimePath = support.isRuntimePath;
in {
  goatcounter = {
    module = import ./goatcounter/module.nix {inherit lib support collectorModule;};
    script = ./goatcounter/import_logs.py;
    options = {
      siteHost = lib.mkOption {
        type = lib.types.strMatching hostname;
        description = "Provisioned GoatCounter site hostname.";
      };
      collectLanguage = lib.mkEnableOption "language metadata delivery to a GoatCounter count API supporting it";
      apiKeyFile = lib.mkOption {
        type = lib.types.strMatching "/[A-Za-z0-9_./-]+";
        description = "Runtime file containing a count-only API key.";
      };
    };
    valid = entry: _: runtimePath entry.apiKeyFile;
    requirements = "apiKeyFile must be a runtime credential path";
    settings = entry: _:
      {inherit (entry) siteHost;}
      // lib.optionalAttrs (entry.collectLanguage or false) {collectLanguage = true;};
    # Normalize only for duplicate detection, never for cursor identity.
    dataset = entry: lib.toLower (lib.removeSuffix "." entry.siteHost);
    keyFile = entry: entry.apiKeyFile;
  };
  umami = {
    module = import ./umami/module.nix {inherit lib support collectorModule;};
    script = ./umami/import_logs.py;
    eventModule = ./umami/send-events.mjs;
    eventOriginDefaults = origin: {hostname = support.httpsOriginHost origin;};
    feedFields = ["hostname"];
    options = {
      websiteId = lib.mkOption {
        type = lib.types.strMatching "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
        description = "Provisioned Umami website UUID.";
      };
      hostname = lib.mkOption {
        type = lib.types.nullOr (lib.types.strMatching hostname);
        default = null;
        description = "Umami hostname; required for standalone logs, otherwise defaults to the source hostname.";
      };
    };
    valid = entry: site: entry.hostname != null || (site != null && canonicalHostname site != null);
    requirements = "set hostname for a standalone logFile; website imports default to the canonical origin hostname";
    settings = entry: site: {
      inherit (entry) websiteId;
      hostname =
        if entry.hostname != null
        then entry.hostname
        else canonicalHostname site;
    };
    dataset = entry: entry.websiteId;
    keyFile = _: null;
  };
}
