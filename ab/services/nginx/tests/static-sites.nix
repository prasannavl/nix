{pkgs}: let
  nginx = import ../default.nix {lib = pkgs.lib;};
  auth = {
    upstream = "127.0.0.1:AUTH_PORT";
    externalScheme = "https";
    publicOrigin = "https://private.test";
  };
  # Numeric placeholders remain valid inputs to the portable renderer.
  session = auth // {upstream = "127.0.0.1:18418";};
  cfg = nginx.renderServers {
    rateLimit = {enable = false;};
    requestTelemetry = true;
    telemetryExcludeHosts = ["groups.test" "ingress.test" "static.test"];
    listenDirectives = ["listen 127.0.0.1:18419;"];
    proxyVhosts = {
      ingress = {
        serverNames = ["ingress.test"];
        upstreams = [session.upstream];
        rateLimit = null;
        authRequest = builtins.removeAttrs session ["publicOrigin"];
      };
      quiet = {
        serverNames = ["quiet.test"];
        upstreams = [session.upstream];
        rateLimit = null;
        accessLog = false;
      };
      observed = {
        serverNames = ["proxy.test"];
        upstreams = [session.upstream];
        rateLimit = null;
      };
    };
    nginxRoutes = {
      noIdentity = {
        mode = "upstream";
        serverName = "public.test";
        path = "/reports";
        websiteMount = true;
        upstreams = [session.upstream];
        rateLimit = null;
        authRequest =
          session
          // {
            allowedGroups = ["engineering"];
            passHeaders = false;
          };
      };
      upstreamHtml = {
        mode = "upstream";
        serverName = "public.test";
        path = "/upstream-page";
        location = "= /upstream-page";
        upstreams = [session.upstream];
        rateLimit = null;
      };
      internalRedirect = {
        mode = "upstream";
        serverName = "public.test";
        path = "/upstream-redirect";
        location = "= /upstream-redirect";
        upstreams = [session.upstream];
        rateLimit = null;
      };
      publicApi = {
        mode = "upstream";
        serverName = "public.test";
        path = "/api/public";
        location = "= /api/public";
        clientMaxBodySize = "2m";
        upstreams = [session.upstream];
        rateLimit = null;
        websiteMount = true;
      };
      signup = {
        mode = "upstream";
        serverName = "product.test";
        path = "/api/early-access";
        location = "= /api/early-access";
        clientMaxBodySize = "2m";
        upstreams = [session.upstream];
        rateLimit = null;
      };
      protectedApi = {
        mode = "upstream";
        serverName = "public.test";
        path = "/api/early-access";
        location = "= /api/early-access";
        clientMaxBodySize = "2m";
        upstreams = [session.upstream];
        rateLimit = null;
        authRequest = session // {allowedGroups = ["engineering"];};
        responseHeaders = [
          {
            name = "Cache-Control";
            value = ''"private, no-store"'';
          }
        ];
      };
    };
    staticSites = {
      static = nginx.mkStaticSite {
        serverNames = ["static.test"];
        singlePageApp = true;
        routes = [
          {
            serverName = "static.test";
            path = "/mounted";
          }
        ];
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
      };
      timing = nginx.mkStaticSite {
        serverNames = ["a-metrics.test" "timing-alias.test"];
        telemetrySite = "a-metrics.test";
        telemetryMode = "metrics";
        analyticsLog = "/tmp/timing-analytics.jsonl";
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
      };
      public = nginx.mkStaticSite {
        serverNames = ["public-alias.test" "public.test"];
        notFoundPage = "404.html";
        absoluteRedirect = false;
        telemetrySite = "public.test";
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        analyticsLog = "/tmp/static-analytics.jsonl";
        analyticsLanguage = true;
        browserPageviews = ["/docs"];
        browserTelemetryOrigin = "https://public.test";
        redirects = [
          {
            from = "/old";
            to = "/new/";
          }
        ];
      };
      private = nginx.mkStaticSite {
        serverNames = ["private.test"];
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        singlePageApp = true;
        authRequest = session;
        analyticsLog = "/tmp/spa-analytics.jsonl";
      };
      restricted = nginx.mkStaticSite {
        serverNames = ["groups.test" "groups-alias.test"];
        notFoundPage = "404.html";
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        authRequest =
          session
          // {
            allowedGroups = ["engineering"];
            publicOrigin = "https://groups.test:8443";
            resolver = "127.0.0.1";
          };
        analyticsLog = "/tmp/groups-analytics.jsonl";
      };
      product = nginx.mkStaticSite {
        serverNames = ["product.test" "product-alias.test"];
        canonicalOrigin = "https://product.test";
        absoluteRedirect = false;
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        authRequest = {
          provider = "uauth";
          upstream = "127.0.0.1:18418";
          publicOrigin = "https://product.test";
          credentialIncludeFile = "/run/uauth-test/nginx-proxy.conf";
        };
      };
      missingCredential = nginx.mkStaticSite {
        serverNames = ["missing-credential.test"];
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        authRequest = {
          provider = "uauth";
          upstream = "127.0.0.1:18418";
          publicOrigin = "https://missing-credential.test";
          credentialIncludeFile = "/run/uauth-missing/nginx-proxy.conf";
        };
      };
      team = nginx.mkStaticSite {
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        authRequest =
          session
          // {
            provider = "oauth2-proxy";
            prefix = "/oauth2";
            resolver = null;
            clientMaxBodySize = null;
            passHeaders = false;
            allowedGroups = ["engineering"];
          };
        routes = [
          {
            serverName = "mounted.test";
            path = "/team";
          }
        ];
      };
      teamAlias = nginx.mkStaticSite {
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        authRequest = session // {allowedGroups = ["engineering"];};
        routes = [
          {
            serverName = "mounted.test";
            path = "/team-alias";
          }
        ];
      };
      mounted = nginx.mkStaticSite {
        rootPath = /tmp;
        mountPath = "SITE_ROOT";
        authRequest = session;
        singlePageApp = true;
        routes = [
          {
            serverName = "mounted.test";
            path = "/docs";
            authRequest = null;
          }
        ];
      };
    };
  };
  telemetrySite = host:
    nginx.mkStaticSite {
      serverNames = [host];
      rootPath = /tmp;
      analyticsLog = "/tmp/static-analytics.jsonl";
      browserPageviews = ["/docs"];
      browserTelemetryOrigin = "https://${host}";
    };
  # A site's ordinary limits must not collide with the shared telemetry budget.
  first.browser-telemetry = telemetrySite "first.test";
  second.docs = telemetrySite "second.test";
  shared = nginx.renderHttpSharedPreambleFor (first // second);
  composed =
    shared
    + nginx.renderer.http {
      includeSharedHttpPreamble = false;
      ingress.http.staticSites = first;
    }
    + nginx.renderStaticServers {
      includeSharedHttpPreamble = false;
      rateLimit.enable = false;
    }
    second;
  vector =
    (import ../../observability/nginx-requests.nix {
      lib = pkgs.lib;
      host = "fixture";
      logPath = "/tmp/request-telemetry.jsonl";
      boundary = "origin";
    })
    // {
      sinks.output = {
        type = "console";
        inputs = ["nginx_request_log" "nginx_request_rollup"];
        encoding.codec = "json";
      };
    };
in
  assert shared == nginx.renderHttpSharedPreamble;
  assert !(pkgs.lib.hasInfix "limit_req_zone" (nginx.renderHttpSharedPreambleFor {}));
    pkgs.runCommand "nginx-static-sites-test" {
      nativeBuildInputs = [pkgs.nginx pkgs.python3 pkgs.vector];
    } ''
      PYTHONPATH=${../../analytics} python3 -B ${./static-sites.py} \
        ${pkgs.writeText "static-sites.conf" cfg} ${../compose} \
        ${pkgs.writeText "nginx-telemetry.json" (builtins.toJSON vector)} \
        ${pkgs.writeText "composed-telemetry.conf" composed}
      touch "$out"
    ''
