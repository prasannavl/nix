# Run each enabled API executable and describe the same listener to its consumers.
{
  lib,
  support,
}: {
  apis,
  defaults,
  unitName,
  nodePreloads,
  reservedListeners,
}: let
  safeName = value: builtins.isString value && builtins.match "[a-z][a-z0-9-]*" value != null;
  listener = app: "${app.listenAddress}:${toString app.port}";
  capability = package: key: package.${key}.${package.outputName or "out"} or null;
  programs = lib.mapAttrs (name: instance:
    instance
    // {
      listenAddress =
        if instance.listenAddress == null
        then defaults.listenAddress or "127.0.0.1"
        else instance.listenAddress;
      port =
        if instance.port == null
        then defaults.port or 3000
        else instance.port;
      unit = unitName name;
      events = capability instance.api "websiteEvents";
      database =
        instance.api.websiteDatabase or (
          if instance.api.websiteRequiresDatabase or false
          then "urlFile"
          else null
        );
    })
  apis;
  supportsEvents = app:
    builtins.isAttrs app.events
    && (app.events.transport or null) == "node-diagnostics"
    && builtins.elem (app.events.runtime or "node") ["node" "bun"]
    && lib.types.ints.positive.check (app.events.protocol or null);
  eventProducers = lib.filterAttrs (_: supportsEvents) programs;
  listeners = lib.groupBy listener (builtins.attrValues programs ++ reservedListeners);
  conflicts = builtins.attrNames (lib.filterAttrs (_: owners: builtins.length owners > 1) listeners);
in {
  services = lib.mapAttrs' (name: app: let
    preloads = builtins.attrValues (nodePreloads.${name} or {});
    preloadOptions = flag: lib.concatMapStringsSep " " (module: "${flag}=${module}") preloads;
  in
    lib.nameValuePair app.unit {
      description = "Website HTTP API for ${app.origin}";
      wantedBy = ["multi-user.target"];
      after = ["network.target"];
      unitConfig.StartLimitIntervalSec = 0;
      environment =
        {
          HOST = app.listenAddress;
          PORT = toString app.port;
          SITE_ORIGIN = app.origin;
        }
        // lib.optionalAttrs (app.database == "sqliteFile") {
          SQLITE_PATH = "/var/lib/${app.unit}/database.sqlite";
        }
        // lib.optionalAttrs (app.databaseUrlFile != null) {
          DATABASE_URL_FILE = "%d/database-url";
        }
        // lib.optionalAttrs (app.trustedProxyIp != null) {
          TRUSTED_PROXY_IP = app.trustedProxyIp;
        }
        // lib.optionalAttrs (supportsEvents app && preloads != []) (
          if (app.events.runtime or "node") == "bun"
          then {BUN_OPTIONS = preloadOptions "--preload";}
          else {NODE_OPTIONS = preloadOptions "--import";}
        );
      serviceConfig =
        {
          ExecStart = lib.getExe app.api;
          LoadCredential = lib.optional (app.databaseUrlFile != null) "database-url:${app.databaseUrlFile}";
          DynamicUser = true;
          Restart = "on-failure";
          RestartSec = "5s";
          LimitCORE = 0;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          UMask = "0077";
        }
        // lib.optionalAttrs (app.database == "sqliteFile") {
          StateDirectory = app.unit;
          StateDirectoryMode = "0700";
        };
    })
  programs;
  connections = {
    http = lib.mapAttrs (_: app: let
      named =
        if app.httpEndpoints == null
        then {}
        else app.httpEndpoints;
    in
      lib.mapAttrs (_: upstreams: {
        upstreams = upstreams;
        inherit (app) origin clientMaxBodySize;
        upstreamHost = (support.httpsOrigin app.origin).authority;
        useUpstreamCsp = true;
      }) ({http = [(listener app)];} // named))
    programs;
    events =
      lib.mapAttrs (_: app: {
        inherit (app) origin unit;
        inherit (app.events) protocol transport;
      })
      eventProducers;
  };
  assertions =
    [
      {
        assertion = lib.allUnique (map (app: app.unit) (builtins.attrValues programs));
        message = "Website API instances must have distinct systemd units.";
      }
      {
        assertion = conflicts == [];
        message = "Multiple local services claim the same listener: ${lib.concatStringsSep ", " conflicts}.";
      }
    ]
    ++ lib.concatLists (lib.mapAttrsToList (name: app: [
        {
          assertion = let
            mainProgram = app.api.meta.mainProgram or null;
          in
            builtins.isString mainProgram && mainProgram != "";
          message = "API ${name}: api requires a package with an executable name in meta.mainProgram.";
        }
        {
          assertion = safeName app.unit && support.privateIPv4Type.check app.listenAddress && lib.types.port.check app.port && app.port >= 1024;
          message = "API ${name}: require a valid unit name and a private, unprivileged listener.";
        }
        {
          assertion =
            if app.databaseUrlFile == null
            then builtins.elem app.database [null "sqliteFile"]
            else builtins.elem app.database [null "urlFile"] && support.isRuntimePath app.databaseUrlFile;
          message = "API ${name}: urlFile requires a runtime databaseUrlFile. sqliteFile uses the unit's private state directory.";
        }
        {
          assertion = app.trustedProxyIp == null || (capability app.api "websiteTrustedProxyIp" == true && support.parseIpAddress app.trustedProxyIp != null);
          message = "API ${name}: trustedProxyIp requires an exact IP address and package support.";
        }
        {
          assertion = app.events == null || supportsEvents app;
          message = "API ${name}: websiteEvents must declare a supported transport and positive protocol version.";
        }
        {
          assertion = app.httpEndpoints == null || lib.all (endpoint: safeName endpoint && lib.all support.validUpstream app.httpEndpoints.${endpoint}) (builtins.attrNames app.httpEndpoints);
          message = "API ${name}: httpEndpoints require safe names and usable upstream destinations.";
        }
      ])
      programs);
}
