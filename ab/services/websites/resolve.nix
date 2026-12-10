# Resolve website declarations into static sites, proxy routes and credential mounts.
{
  lib,
  nginx,
  support,
  backendOptions,
}: {
  settings,
  pageLogs ? {},
  httpServices ? {},
  serviceMountError ? _: null,
  uauthInstances ? {},
}: let
  backendDefaults = lib.mapAttrs (_: option: option.default) backendOptions;
  access = import ./access.nix {inherit lib nginx settings support uauthInstances;};
  routes = import ./routes.nix {
    inherit lib settings access support serviceMountError;
    httpServices = lib.mapAttrs (_: lib.mapAttrs (_: endpoint: backendDefaults // endpoint)) httpServices;
  };
  sites = lib.mapAttrs (_: site:
    site
    // {
      serverNames = [(support.httpsOriginHost site.origin)] ++ site.aliases;
    })
  (lib.filterAttrs (_: site: site.enable) settings.sites);
  resolved = lib.mapAttrs routes.resolveSite sites;
  # Host ownership and telemetry can be evaluated before materializing protected
  # nginx locations. Invalid policies are reported by their own assertions.
  hosts =
    lib.mapAttrs (name: site: {
      inherit (site) serverNames;
      telemetrySite = support.httpsOriginHost site.origin;
      canonicalOrigin =
        if resolved.${name}.originBound
        then site.origin
        else null;
    })
    sites;
  credentialDirectories = lib.unique (lib.concatMap (site: site.credentialDirectories) (builtins.attrValues resolved));
in {
  assertions =
    lib.mapAttrsToList (name: site: {
      assertion =
        builtins.match "[a-z][a-z0-9-]*" name
        != null
        && support.httpsOriginHost site.origin != null
        && builtins.all (host: support.httpsOriginHost ("https://" + host) == host) site.serverNames
        && lib.allUnique site.serverNames
        && resolved.${name}.rootValid;
      message = "Website ${name}: validate name, canonical origin and access policy.";
    })
    sites
    ++ map (message: {
      assertion = false;
      message = message;
    }) (nginx.rootHostnameConflicts {staticSites = sites;})
    ++ access.assertions
    ++ routes.assertions
    ++ lib.concatMap (site: site.assertions) (builtins.attrValues resolved);
  projection = {
    hosts = hosts;
    staticSites = lib.mapAttrs (name: site:
      nginx.mkStaticSite {
        inherit (hosts.${name}) serverNames telemetrySite canonicalOrigin;
        inherit (site) redirects index singlePageApp;
        absoluteRedirect = false;
        notFoundPage = site.notFoundPage or null;
        rootPath = site.root;
        inherit (resolved.${name}) authRequest;
        reservedPaths = lib.unique (nginx.staticReservedPaths ++ resolved.${name}.reservedPaths);
        cacheControl = "no-cache";
        analyticsLog = pageLogs.${name} or null;
        analyticsLanguage = site.pageLogLanguage or false;
        browserPageviews = site.browserPageviews or [];
        browserTelemetryOrigin = site.origin;
      })
    sites;
    nginxRoutes = lib.concatMapAttrs (_: site: site.nginxRoutes) resolved;
    inherit credentialDirectories;
  };
}
