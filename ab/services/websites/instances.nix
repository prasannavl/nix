# Named deployments project into ordinary hosting and HTTP API configurations.
# Collectors and other consumers extend the instance schema with their own settings.
{
  lib,
  support,
  aliasesFor,
  siteOptions,
  routeOptions,
  clientMaxBodySize,
}: let
  staticOptions = lib.getAttrs ["aliases" "index" "singlePageApp" "notFoundPage" "redirects" "routes" "pageLog" "pageLogLanguage" "browserPageviews"] siteOptions;
  apiOptions = {
    inherit clientMaxBodySize;
    listenAddress = lib.mkOption {
      type = support.privateIPv4Type;
      description = "Private listener address.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      description = "Private listener port.";
    };
    httpEndpoints = lib.mkOption {
      type = lib.types.attrsOf (lib.types.nonEmptyListOf lib.types.str);
      description = "Named advertised HTTP upstreams. The http endpoint defaults to the listener.";
    };
    databaseUrlFile = lib.mkOption {
      type = lib.types.str;
      description = "Runtime database URL credential for a urlFile API. A sqliteFile API uses its private state directory.";
    };
    trustedProxyIp = lib.mkOption {
      type = lib.types.str;
      description = "Exact socket peer allowed to assert X-Real-IP when the package supports it.";
    };
  };
  resolvePrograms = import ./programs.nix {inherit lib support;};
  # Unspecified settings retain the serving module's own defaults.
  optional = option:
    lib.mkOption {
      type = lib.types.nullOr option.type;
      default = null;
      inherit (option) description;
    };
  configured = options: instance:
    lib.filterAttrs (_: value: value != null) (builtins.intersectAttrs options instance);
  # Route fragments from different owners are completed by hosting after they merge.
  routeSettings = route:
    lib.filterAttrs (_: value: value != null) (builtins.removeAttrs route ["access"])
    // lib.optionalAttrs (route.access.policy != null) {inherit (route) access;};
  publishedPath = lib.types.coercedTo lib.types.str (path: {path = path;}) (lib.types.submodule {
    options = {
      path = lib.mkOption {type = lib.types.str;};
      endpoint = lib.mkOption {
        type = lib.types.str;
        default = "http";
        description = "Advertised HTTP endpoint for this path.";
      };
      access.policy = siteOptions.access.policy;
      rateLimit = routeOptions.rateLimit;
    };
  });
  hasOrigin = instance: support.httpsOriginHost instance.origin != null;
  sourceCount = instance: lib.count (v: v != null) [instance.static instance.api (instance.collector or null)];
in {
  # Supply overridable package defaults. Hosts enable each instance independently.
  mk = settings: lib.mapAttrs (_: lib.mkDefault) ({enable = false;} // settings);

  # Enable a site at the first hostname, with aliases derived from its effective origin.
  serve = hostNames: {config, ...}:
    assert lib.assertMsg (hostNames == null || (builtins.isList hostNames && hostNames != [])) "websites.instances.serve expects a nonempty hostname list or null to use the package origin";
      {enable = true;}
      // lib.optionalAttrs (hostNames != null) {
        # The host selects the origin above package defaults; explicit settings still win.
        origin = lib.mkOverride 900 "https://${builtins.head hostNames}";
        aliases = lib.mkDefault (aliasesFor config.origin hostNames);
      };

  select = instances: let
    enabled = lib.filterAttrs (_: instance: instance.enable) instances;
  in {
    enabled = enabled;
    sites = lib.filterAttrs (_: instance: instance.static != null && hasOrigin instance) enabled;
    apis = lib.filterAttrs (_: instance: instance.api != null && hasOrigin instance) enabled;
    collectors = lib.mapAttrs (_: instance: instance.collector) (lib.filterAttrs (_: instance: (instance.collector or null) != null) enabled);
  };

  options =
    (lib.mapAttrs (_: optional) (staticOptions // apiOptions))
    // {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Activate this instance in the deployment.";
      };
      static = optional siteOptions.root;
      routes = optional (siteOptions.routes
        // {
          type = lib.types.attrsOf (lib.types.submodule {
            options =
              routeOptions
              // {
                endpoint = optional routeOptions.endpoint;
                match = optional routeOptions.match;
              };
          });
        });
      api = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "HTTP server package. Starts meta.mainProgram with HOST, PORT and SITE_ORIGIN.";
      };
      origin = optional siteOptions.origin;
      access.policy =
        siteOptions.access.policy
        // {
          description = "Whole-site access policy. Null uses the hosting configuration for this site.";
        };
      publish = lib.genAttrs ["exact" "prefix"] (match:
        lib.mkOption {
          type = lib.types.listOf publishedPath;
          default = [];
          description = "API path claims with ${match} matching on this instance's origin.";
        });
    };

  # Other modules may also supply sites. Validate publication against all enabled owners.
  resolve = {
    selection,
    enabledSites,
    defaults ? {},
    unitName ? name: name,
    nodePreloads ? {},
    reservedListeners ? [],
  }: let
    programs = resolvePrograms {
      inherit (selection) apis;
      inherit defaults unitName nodePreloads reservedListeners;
    };
    claimsFor = name: instance: let
      claims = match:
        map (entry: {
          inherit (entry) path;
          inherit (instance) origin;
          route =
            routeSettings (builtins.removeAttrs entry ["path"])
            // {
              service = name;
              match = match;
            };
        })
        instance.publish.${match};
    in
      claims "exact" ++ claims "prefix";
    claims = lib.concatLists (lib.mapAttrsToList claimsFor selection.apis);
    # Preserve all owners until validation, including duplicates within one declaration.
    claimsByOrigin = lib.mapAttrs (_: lib.groupBy (claim: claim.path)) (lib.groupBy (claim: claim.origin) claims);
    ownersByOrigin = lib.groupBy (name: enabledSites.${name}.origin) (builtins.attrNames enabledSites);
  in {
    routesFor = name:
      if claims == [] || !(enabledSites ? ${name})
      then {}
      else lib.mapAttrs (_: entries: (builtins.head entries).route) (claimsByOrigin.${enabledSites.${name}.origin} or {});
    sites = lib.mapAttrs (_: instance:
      (configured staticOptions instance)
      // {
        inherit (instance) origin;
        enable = true;
        root = instance.static;
      }
      // lib.optionalAttrs (instance.routes != null) {routes = lib.mapAttrs (_: routeSettings) instance.routes;}
      // lib.optionalAttrs (instance.access.policy != null) {inherit (instance) access;})
    selection.sites;
    inherit (programs) services connections;
    assertions =
      lib.concatLists (lib.mapAttrsToList (name: instance: [
          {
            assertion = builtins.match "[a-z][a-z0-9-]*" name != null && sourceCount instance == 1;
            message = "Instance ${name}: use a safe name and select exactly one of static, api or collector.";
          }
          {
            assertion =
              if (instance.collector or null) != null
              then instance.origin == null
              else hasOrigin instance;
            message = "Instance ${name}: static sites and APIs require a canonical HTTPS origin; collectors have no website origin.";
          }
          {
            assertion = instance.static != null || (configured staticOptions instance == {} && instance.access.policy == null);
            message = "Instance ${name}: static hosting settings require a static package.";
          }
          {
            assertion = instance.api != null || (configured apiOptions instance == {} && instance.publish.exact == [] && instance.publish.prefix == []);
            message = "Instance ${name}: listener settings and published paths require an API package.";
          }
        ])
        selection.enabled)
      ++ programs.assertions
      ++ lib.mapAttrsToList (origin: owners: {
        assertion = builtins.length owners == 1;
        message = "Website origin ${origin} has multiple owners: ${lib.concatStringsSep ", " owners}.";
      })
      ownersByOrigin
      ++ lib.concatLists (lib.mapAttrsToList (origin: paths:
        [
          {
            assertion = ownersByOrigin ? ${origin};
            message = "API paths published on ${origin} require an enabled website with that exact origin.";
          }
        ]
        ++ lib.mapAttrsToList (path: entries: {
          assertion = builtins.length entries == 1;
          message = "Duplicate publication of ${origin}${path} by ${lib.concatMapStringsSep ", " (entry: entry.route.service) entries}.";
        })
        paths)
      claimsByOrigin);
  };
}
