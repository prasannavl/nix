# Serve the website projection with the existing Podman nginx runtime.
{
  stackName,
  runtime,
  servicesPath ? ["services" stackName],
  instanceName ? "nginx",
  logDirectory ? "/var/log/${stackName}/${instanceName}",
  additionalSites ? {},
}: {
  ab,
  config,
  lib,
  ...
}: let
  inherit (ab.services) nginx support websites;
  cfg = lib.getAttrFromPath servicesPath config;
  web = cfg.websites;
  telemetry = cfg.observability.nginx;
  projection = web.projection;
  stack = config.services.podman-compose.${stackName};
  instance = stack.instances.${instanceName};
  inherit (runtime) user;
  group = config.users.users.${user}.group;
  # Low-level sites may select a mode or inherit the same host policy as managed sites.
  # Select only serving hosts: a canonical alias redirects before nginx writes this log.
  extraSites = lib.mapAttrs (_: site: let
    canonical = support.httpsOriginHost (site.canonicalOrigin or null);
    servingHosts =
      if canonical == null
      then site.serverNames
      else [canonical];
    hosts = lib.intersectLists servingHosts (site.telemetryHosts or servingHosts);
    telemetryHosts = lib.subtractLists (telemetry.excludeHosts or []) hosts;
  in
    site
    // {
      inherit telemetryHosts;
      routes = site.routes or [];
      telemetryMode =
        if telemetryHosts == []
        then "off"
        else site.telemetryMode or telemetry.requests.default;
    })
  additionalSites;
  staticSites = projection.staticSites // extraSites;
  # A path mount can add a vhost with no root site to own its request policy.
  routeOnlyHosts =
    lib.subtractLists
    (lib.concatMap (site: site.serverNames) (builtins.attrValues staticSites))
    (lib.concatMap (site: map (route: route.serverName) site.routes) (builtins.attrValues extraSites));
  credentialVolumes = map (path: "${path}:${path}:ro") projection.credentialDirectories;
  logMount = web.active || telemetry.requestsActive;
in {
  imports = [
    (nginx.logsModule {
      inherit servicesPath stackName runtime;
      boundary = "origin";
      inherit (web) logDirectory;
      pageLogs = web.pageLogFiles;
      consumers = cfg.connections.pageConsumers or {};
    })
    (websites.module {
      optionPath = servicesPath ++ ["websites"];
      httpServices = cfg.connections.http or {};
      # Native loopback is unreachable from the nginx container.
      uauthInstances = lib.filterAttrs (_: fact: fact.listenAddress != "127.0.0.1") (cfg.uauth.identityFacts or {});
      serviceMountError = endpoint: let
        loopback = lib.findFirst support.isLoopbackUpstream null endpoint.upstreams;
      in
        if loopback == null
        then null
        else "advertises ${loopback}, which is host loopback. Publish an endpoint reachable from the nginx container, or remove this mount.";
      rendererLogPath = file: "/var/log/nginx/${builtins.baseNameOf file}";
      inherit (telemetry) requests;
      excludeHosts = telemetry.excludeHosts or [];
    })
    (import ../websites/request-module.nix {
      servicesPath = servicesPath;
      additionalRequestsActive = lib.any (site: site.telemetryMode != "off") (builtins.attrValues extraSites);
    })
  ];

  config = lib.mkMerge [
    (lib.setAttrByPath (servicesPath ++ ["websites" "logDirectory"]) (lib.mkOptionDefault logDirectory))
    {
      assertions = [
        {
          assertion = builtins.intersectAttrs web.enabledSites additionalSites == {};
          message = "nginx: additional static site names must be distinct from managed websites.";
        }
      ];
      systemd.tmpfiles.rules = lib.mkIf logMount (
        ["d ${web.logDirectory} 0750 ${user} ${group} -"]
        ++ map (file: "f ${file} 0640 ${user} ${group} -") (builtins.attrValues web.pageLogFiles)
      );

      services.podman-compose = lib.mkIf (staticSites != {}) {
        ${stackName}.instances.${instanceName} = {
          source = nginx.composeSource;
          entryFile = ["compose.yml" "compose.override.yml"] ++ lib.optional (credentialVolumes != []) "compose.auth.yml";
          files =
            nginx.baseFiles
            // {
              ".env".text =
                "NGINX_HTTP_PORT=${toString instance.exposedPorts.http.port}\n"
                + lib.optionalString logMount "NGINX_LOG_DIR=${web.logDirectory}\n";
              "conf.d/srv-http-default.conf".text =
                nginx.renderStaticServers {
                  requestTelemetry = telemetry.requestsActive;
                  telemetryExcludeHosts = (telemetry.excludeHosts or []) ++ routeOnlyHosts;
                  inherit (projection) nginxRoutes;
                }
                staticSites;
              "compose.override.yml".text = nginx.staticSiteComposeOverride staticSites;
            }
            // lib.optionalAttrs (credentialVolumes != []) {
              "compose.auth.yml".text = lib.generators.toYAML {} {
                services.nginx.volumes = credentialVolumes;
              };
            };
        };
      };
    }
  ];
}
