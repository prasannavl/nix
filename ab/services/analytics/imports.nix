{
  lib,
  pkgs,
  support,
  adapters,
  endpointFor,
  options,
  readerRuntime,
}: {
  adapter,
  imports,
  sources ? {},
  logFiles ? {},
  local,
  user,
  namespace ? readerRuntime.defaultNamespace,
}: let
  spec = adapters.${adapter};
  endpoint = endpointFor local;
  siteFor = entry:
    if entry.website != null && (sources.${entry.website}.pageview or false)
    then sources.${entry.website}
    else null;
  logFor = entry:
    if entry.website == null
    then entry.logFile
    else logFiles.${entry.website} or null;

  # Reverse lookup for inventory only; file readers never request a producer.
  siteByLog = lib.mapAttrs' (name: path: lib.nameValuePair path name) logFiles;

  # Validate requests against declared sites, not the log files they request.
  checks = name: entry: let
    site = siteFor entry;
    label = "${adapter} log import ${name}";
  in [
    {
      assertion =
        if entry.website == null
        then support.isRuntimePath entry.logFile
        else entry.logFile == null && site != null;
      message = "${label}: set exactly one of an enabled website or a standalone runtime logFile.";
    }
    {
      assertion = endpoint.valid entry;
      message = "${label}: enable the local collector or specify a private address and positive port.";
    }
    {
      assertion = options.reader.interval.type.check entry.interval;
      message = "${label}: interval must be a positive whole-number duration (s, m/min, h, d, w).";
    }
    {
      assertion = builtins.stringLength name <= 129 && builtins.match "[a-zA-Z0-9][a-zA-Z0-9_.-]*" name != null && spec.valid entry site;
      message = "${label}: use a unit-safe name; ${spec.requirements}.";
    }
  ];
  checked = lib.mapAttrs checks imports;
  validImports = lib.filterAttrs (name: _: lib.all (check: check.assertion) checked.${name}) imports;
  # Source requests depend only on declared producer facts. Resolved file
  # validation happens downstream, after the website registry has published
  # the requested logs. An invalid path cannot produce a consumer.
  readyImports = lib.filterAttrs (_: entry: support.isRuntimePath (logFor entry)) validImports;
  deliveries =
    lib.mapAttrs (name: entry: let
      address = endpoint.resolve entry;
      source =
        if entry.website != null
        then siteFor entry
        else sources.${siteByLog.${logFor entry} or ""} or null;
      browserRoutes =
        if source == null
        then []
        else source.browserRoutes or [];
      settings =
        {logFile = logFor entry;}
        // address
        // spec.settings entry (siteFor entry)
        // lib.optionalAttrs (browserRoutes != []) {inherit browserRoutes;};
      dataset = spec.dataset entry;
      reader = import ./consumer.nix {
        inherit lib pkgs name adapter user settings namespace;
        inherit (readerRuntime) pythonPath;
        inherit (spec) script;
        inherit (entry) interval;
        keyFile = spec.keyFile entry;
        after = lib.optional (endpoint.isLocal entry && (local.unit or null) != null) local.unit;
      };
    in {
      inherit reader;
      key = [settings.logFile address dataset];
      feed =
        lib.getAttrs (spec.feedFields or []) settings
        // {
          inherit name dataset;
          unit = reader.unitName;
          website =
            if entry.website != null
            then entry.website
            else siteByLog.${settings.logFile} or null;
          signal = "pageview";
          collector = adapter;
          endpoint = address;
          delivery = "checkpointed";
        };
    })
    readyImports;
  consumers = lib.mapAttrs (_: delivery: delivery.reader) deliveries;
in
  assert readerRuntime.checkNamespace namespace; {
    options = options.reader // endpoint.options // spec.options;
    requestedSources =
      lib.unique (lib.concatMap (entry:
          lib.optional (entry.website != null) entry.website) (builtins.attrValues validImports));
    assertions =
      lib.concatLists (builtins.attrValues checked)
      ++ lib.mapAttrsToList (name: entry: {
        assertion = support.isRuntimePath (logFor entry);
        message = "${adapter} log import ${name}: the producer must resolve to a canonical runtime log path.";
      })
      validImports
      ++ [
        {
          assertion = lib.allUnique (map (d: d.key) (builtins.attrValues deliveries));
          message = "${adapter} log imports must not target the same dataset at the same endpoint from the same log twice.";
        }
      ];
    services = lib.mapAttrs' (_: consumer: lib.nameValuePair consumer.unitName consumer.service) consumers;
    paths = lib.mapAttrs' (_: consumer: lib.nameValuePair consumer.unitName consumer.path) consumers;
    timers = lib.mapAttrs' (_: consumer: lib.nameValuePair consumer.unitName consumer.timer) consumers;
    pageFeeds = builtins.filter (feed: feed.website != null) (lib.mapAttrsToList (_: d: d.feed) deliveries);
    consumerFacts = lib.mapAttrs' (_: consumer: lib.nameValuePair consumer.unitName consumer.fact) consumers;
  }
