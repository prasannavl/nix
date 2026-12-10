{lib}: let
  ingressComposerLib = import ./ingress-composer.nix;
  telemetry = import ./request-telemetry.nix {inherit lib;};
  httpsOrigin = import ../support/origin.nix {inherit lib;};
  ingressPolicy = import ./ingress-policy.nix {inherit lib;};
  rateLimitProfiles = {
    default = ingressPolicy.defaultRateLimitProfile;
    telemetry =
      ingressPolicy.defaultRateLimitProfile
      // {
        requestsPerSecond = 2;
        requestsPerSecondBurst = 12;
        requestsPerMinute = 60;
        requestsPerMinuteBurst = 30;
      };
    web =
      ingressPolicy.defaultRateLimitProfile
      // {
        requestsPerSecond = 30;
        requestsPerSecondBurst = 300;
        requestsPerMinute = null;
        requestsPerMinuteBurst = null;
      };
  };
  mkTimeout = value:
    if builtins.isAttrs value
    then {
      proxyReadTimeout = value.read;
      proxySendTimeout = value.send;
    }
    else {
      proxyReadTimeout = value;
      proxySendTimeout = value;
    };
  mkTimeouts = values: builtins.mapAttrs (_: mkTimeout) values;
  redirectStatusType = lib.types.enum [
    301
    302
    303
    307
    308
  ];
  rootRedirectTypeDef = lib.types.submodule {
    options = {
      path = lib.mkOption {
        type = lib.types.str;
        description = "Path to redirect exact root requests to.";
      };

      status = lib.mkOption {
        type = redirectStatusType;
        default = 307;
        description = "HTTP redirect status for exact root requests.";
      };
    };
  };
  redirectVhostTypeDef = lib.types.submodule {
    options = {
      serverNames = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "Hostname(s) served by this nginx redirect vhost.";
      };

      target = lib.mkOption {
        type = lib.types.str;
        description = "Absolute URL or path nginx should redirect all requests to.";
      };

      status = lib.mkOption {
        type = redirectStatusType;
        default = 307;
        description = "HTTP redirect status for requests to this vhost.";
      };

      preserveQuery = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to append the incoming query string to the redirect target.";
      };
    };
  };
  proxyVhostTypeDef = lib.types.submodule {
    options = {
      service = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Compose service name nginx should depend on for this vhost.";
      };

      serverNames = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "Hostname(s) served by this nginx proxy vhost.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        description = "Local backend port nginx should forward to.";
      };

      upstreams = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "Backend server addresses (host:port).";
      };

      upstreamProtocol = lib.mkOption {
        type = lib.types.enum [
          "http"
          "https"
        ];
        default = "http";
        description = "Protocol nginx should use when proxying to this backend.";
      };

      upstreamHost = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional origin host for the Host header when proxying to this backend.";
      };

      upstreamTlsName = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "auto";
        description = "TLS SNI name for HTTPS upstreams. \"auto\" derives it from upstreamHost when upstreamHost is host-only; null disables SNI.";
      };

      upstreamCaCertificate = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "CA bundle nginx should use to verify HTTPS upstream certificates. When null, upstream certificate verification is not enabled by this renderer.";
      };

      prependPath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional fixed path prefix to prepend when proxying to this backend.";
      };

      rootRedirect = lib.mkOption {
        type = lib.types.nullOr rootRedirectTypeDef;
        default = null;
        description = "Optional redirect for exact root requests before proxying other paths.";
      };

      rateLimit = lib.mkOption {
        type = lib.types.nullOr ingressPolicy.rateLimitProfileType;
        default = null;
        description = "Optional resolved ingress rate-limiting policy for this proxy vhost.";
      };

      useUpstreamCsp = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "If true, suppress nginx's global Content-Security-Policy for this vhost and let the upstream's CSP pass through. Other security headers remain applied.";
      };

      useUpstreamReferrer = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "If true, suppress nginx's global Referrer-Policy for this vhost and let the upstream's Referrer-Policy pass through. Other security headers remain applied.";
      };

      useUpstreamPermissionsPolicy = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "If true, suppress nginx's global Permissions-Policy for this vhost and let the upstream's Permissions-Policy pass through. Other security headers remain applied.";
      };

      accessLog = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to inherit nginx access logging for this vhost.";
      };

      proxyBufferSize = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx proxy_buffer_size override for large upstream response headers.";
      };

      proxyBuffering = lib.mkOption {
        type = lib.types.nullOr lib.types.bool;
        default = null;
        description = "Optional nginx proxy_buffering override for streaming upstream responses.";
      };

      proxyReadTimeout = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx proxy_read_timeout override for long-running upstream responses.";
      };

      proxySendTimeout = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx proxy_send_timeout override for long-running upstream requests.";
      };

      clientMaxBodySize = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx client_max_body_size override for uploads to this vhost.";
      };

      proxyCookiePath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional replacement path for nginx proxy_cookie_path. Defaults to the served route prefix.";
      };

      proxyRedirects = lib.mkOption {
        type = lib.types.listOf proxyRedirectTypeDef;
        default = [];
        description = "Additional nginx proxy_redirect rewrites to apply before the default path-preserving redirect rewrite.";
      };

      responseHeaders = lib.mkOption {
        type = lib.types.listOf responseHeaderTypeDef;
        default = [];
        description = "Additional nginx response headers to add in this vhost's proxy location.";
      };

      requestHeaders = lib.mkOption {
        type = lib.types.listOf responseHeaderTypeDef;
        default = [];
        description = "Additional nginx request headers to set before proxying to this vhost's upstream.";
      };

      proxyMethod = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx proxy_method override for requests to this vhost.";
      };

      proxyPassRequestBody = lib.mkOption {
        type = lib.types.nullOr lib.types.bool;
        default = null;
        description = "Optional nginx proxy_pass_request_body override for requests to this vhost.";
      };

      proxySetBody = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx proxy_set_body expression for requests to this vhost.";
      };

      proxyRewritePath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional fixed upstream request path rewrite for this vhost.";
      };

      errorRedirects = lib.mkOption {
        type = lib.types.listOf errorRedirectTypeDef;
        default = [];
        description = "Optional upstream error statuses to convert into redirects from this vhost.";
      };

      authRequest = lib.mkOption {
        type = lib.types.nullOr authRequestTypeDef;
        default = null;
        description = "Optional nginx auth_request integration for this proxy vhost.";
      };
    };
  };

  authTransportOptions = {
    provider = lib.mkOption {
      type = lib.types.enum ["oauth2-proxy" "uauth"];
      default = "oauth2-proxy";
      description = "Forward-auth provider implementation.";
    };

    upstream = lib.mkOption {
      type = lib.types.str;
      default = "oauth2-proxy:4180";
      description = "Plain host:port for the auth provider nginx should proxy to.";
    };

    resolver = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx resolver directive value used to resolve the auth provider at request time.";
    };

    externalScheme = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional externally visible URL scheme for auth redirects and forwarded scheme headers.";
    };

    prefix = lib.mkOption {
      type = lib.types.str;
      default = "/oauth2";
      description = "Path prefix mounted for the auth provider callbacks and sign-in flow.";
    };

    publicOrigin = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Public HTTPS origin. OAuth2 preserves the serving hostname and uses the external port; uauth binds to the exact origin.";
    };

    credentialIncludeFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Runtime nginx include setting X-Uauth-Proxy-Key; never a store secret.";
    };

    passHeaders = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to forward authenticated identity headers to the upstream.";
    };

    clientMaxBodySize = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx client_max_body_size override for the internal auth request location.";
    };
  };
  authPolicyOptions = {
    allowedGroups = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Any of these trusted OAuth2 groups may access the resource.";
    };

    policy = lib.mkOption {
      type = lib.types.enum ["approved" "admin"];
      default = "approved";
      description = "uauth authorization policy.";
    };
  };
  authRequestTypeDef = lib.types.submodule {
    options = authTransportOptions // authPolicyOptions;
  };

  proxyRedirectTypeDef = lib.types.submodule {
    options = {
      from = lib.mkOption {
        type = lib.types.str;
        description = "Upstream Location value or nginx proxy_redirect pattern to rewrite.";
      };

      to = lib.mkOption {
        type = lib.types.str;
        description = "Replacement Location value for nginx proxy_redirect.";
      };
    };
  };

  responseHeaderTypeDef = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "Response header name to add.";
      };

      value = lib.mkOption {
        type = lib.types.str;
        description = "Nginx response header value expression.";
      };
    };
  };

  errorRedirectTypeDef = lib.types.submodule {
    options = {
      status = lib.mkOption {
        type = lib.types.ints.positive;
        description = "Upstream error status to redirect.";
      };

      redirectStatus = lib.mkOption {
        type = redirectStatusType;
        default = 307;
        description = "Redirect status nginx should return for this intercepted upstream error.";
      };

      target = lib.mkOption {
        type = lib.types.str;
        description = "Absolute URL or path nginx should redirect to for this intercepted upstream error.";
      };
    };
  };

  routeOptions = {
    service = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Compose service name nginx should depend on for this route.";
    };

    mode = lib.mkOption {
      type = lib.types.enum [
        "static"
        "upstream"
      ];
      description = "Whether this route proxies to an upstream backend or a static site tree.";
    };

    serverName = lib.mkOption {
      type = lib.types.str;
      description = "Hostname served by this nginx route.";
    };

    path = lib.mkOption {
      type = lib.types.str;
      description = "Path prefix on the host vhost that nginx should mount.";
    };

    location = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional full nginx location match expression, such as '= /api/upload' or '~ ^/api/.*/upload$'. When set, path is still used for route-local rewrite and cookie path defaults.";
    };

    port = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = "Optional local backend port nginx should forward to.";
    };

    upstreams = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Backend server addresses (host:port).";
    };

    resolver = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx resolver directive value used to resolve this route's single upstream at request time.";
    };

    upstreamProtocol = lib.mkOption {
      type = lib.types.enum [
        "http"
        "https"
      ];
      default = "http";
      description = "Protocol nginx should use when proxying to this backend route.";
    };

    upstreamHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional origin host for the Host header when proxying to this backend route.";
    };

    upstreamTlsName = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "auto";
      description = "TLS SNI name for HTTPS upstream routes. \"auto\" derives it from upstreamHost when upstreamHost is host-only; null disables SNI.";
    };

    upstreamCaCertificate = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "CA bundle nginx should use to verify HTTPS upstream route certificates. When null, upstream certificate verification is not enabled by this renderer.";
    };

    prependPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional fixed path prefix to prepend when proxying to this backend route.";
    };

    stripPath = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether nginx should strip the configured path prefix before proxying to the backend.";
    };

    siteMountPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Mounted static-site directory for static routes.";
    };

    siteIndex = lib.mkOption {
      type = lib.types.str;
      default = "index.html";
      description = "Index file name for static routes.";
    };

    siteSinglePageApp = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether static routes should fall back to their index file for unknown paths.";
    };

    rateLimit = lib.mkOption {
      type = lib.types.nullOr ingressPolicy.rateLimitProfileType;
      default = null;
      description = "Optional resolved ingress rate-limiting policy for this route.";
    };

    useUpstreamCsp = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "If true, suppress nginx's global Content-Security-Policy for this route and let the upstream's CSP pass through. Other security headers remain applied.";
    };

    useUpstreamReferrer = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "If true, suppress nginx's global Referrer-Policy for this route and let the upstream's Referrer-Policy pass through. Other security headers remain applied.";
    };

    useUpstreamPermissionsPolicy = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "If true, suppress nginx's global Permissions-Policy for this route and let the upstream's Permissions-Policy pass through. Other security headers remain applied.";
    };

    proxyBufferSize = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx proxy_buffer_size override for large upstream response headers.";
    };

    proxyBuffering = lib.mkOption {
      type = lib.types.nullOr lib.types.bool;
      default = null;
      description = "Optional nginx proxy_buffering override for streaming upstream responses.";
    };

    proxyReadTimeout = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx proxy_read_timeout override for long-running upstream responses.";
    };

    proxySendTimeout = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx proxy_send_timeout override for long-running upstream requests.";
    };

    proxyRequestBuffering = lib.mkOption {
      type = lib.types.nullOr lib.types.bool;
      default = null;
      description = "Optional nginx proxy_request_buffering override for streaming large request bodies to the upstream.";
    };

    clientMaxBodySize = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[0-9]+[kKmMgG]?");
      default = null;
      description = "Optional nginx client_max_body_size override for uploads to this route.";
    };

    proxyCookiePath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional replacement path for nginx proxy_cookie_path. Defaults to the served route prefix.";
    };

    proxyRedirects = lib.mkOption {
      type = lib.types.listOf proxyRedirectTypeDef;
      default = [];
      description = "Additional nginx proxy_redirect rewrites to apply before the default path-preserving redirect rewrite.";
    };

    responseHeaders = lib.mkOption {
      type = lib.types.listOf responseHeaderTypeDef;
      default = [];
      description = "Additional nginx response headers to add in this route's proxy location.";
    };

    requestHeaders = lib.mkOption {
      type = lib.types.listOf responseHeaderTypeDef;
      default = [];
      description = "Additional nginx request headers to set before proxying to this route's upstream.";
    };

    proxyMethod = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx proxy_method override for requests to this route.";
    };

    proxyPassRequestBody = lib.mkOption {
      type = lib.types.nullOr lib.types.bool;
      default = null;
      description = "Optional nginx proxy_pass_request_body override for requests to this route.";
    };

    proxySetBody = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional nginx proxy_set_body expression for requests to this route.";
    };

    proxyRewritePath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional fixed upstream request path rewrite for this route.";
    };

    errorRedirects = lib.mkOption {
      type = lib.types.listOf errorRedirectTypeDef;
      default = [];
      description = "Optional upstream error statuses to convert into redirects from this route.";
    };

    authRequest = lib.mkOption {
      type = lib.types.nullOr authRequestTypeDef;
      default = null;
      description = "Optional nginx auth_request integration for this route.";
    };
  };
  routeTypeDef = lib.types.submodule {options = routeOptions;};

  streamProxyTypeDef = lib.types.submodule {
    options = {
      listenPort = lib.mkOption {
        type = lib.types.port;
        description = "Host/container port nginx stream should listen on.";
      };

      protocol = lib.mkOption {
        type = lib.types.enum [
          "tcp"
          "udp"
        ];
        default = "tcp";
        description = "Transport protocol for this nginx stream proxy.";
      };

      upstreams = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "Plain upstream host:port nginx stream should proxy to.";
      };

      serverNames = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Optional TLS SNI names for this stream proxy.";
      };

      proxyConnectTimeout = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx stream proxy_connect_timeout override.";
      };

      proxyTimeout = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional nginx stream proxy_timeout override.";
      };
    };
  };

  upstreamHeaderFlags = src: {
    useUpstreamCsp = src.useUpstreamCsp or false;
    useUpstreamReferrer = src.useUpstreamReferrer or false;
    useUpstreamPermissionsPolicy = src.useUpstreamPermissionsPolicy or false;
  };

  isStreamProtocol = protocol: protocol == "tcp" || protocol == "udp";

  # When a location opts any security header out to the upstream, nginx's
  # replace-not-merge add_header inheritance means we must re-declare every
  # non-opted-out header at location scope. X-Content-Type-Options is always
  # re-declared; the rest are included only when not opted out.
  mkLocationSecurityHeaderIncludes = src: let
    flags = upstreamHeaderFlags src;
    hasResponseHeaders = (src.responseHeaders or []) != [];
    anyOptOut =
      flags.useUpstreamCsp
      || flags.useUpstreamReferrer
      || flags.useUpstreamPermissionsPolicy;
    anyLocationAddHeader = anyOptOut || hasResponseHeaders;
    include = file: "        include /etc/nginx/conf.d/lib/${file};\n";
  in
    lib.optionalString anyLocationAddHeader (
      include "http-security-xcto.conf"
      + lib.optionalString (!flags.useUpstreamReferrer) (include "http-security-referrer.conf")
      + lib.optionalString (!flags.useUpstreamPermissionsPolicy) (include "http-security-permissions.conf")
      + lib.optionalString (!flags.useUpstreamCsp) (include "http-security-csp.conf")
    );

  mkProxyVhost = {defaultHost ? "localhost"}: serviceName: portName: portCfg: let
    nginxHostNames = portCfg.nginxHostNames or [];
    upstreamProtocol = portCfg.upstreamProtocol or "http";
    upstreams =
      if (portCfg.upstreams or null) != null
      then portCfg.upstreams
      else ["${defaultHost}:${toString portCfg.port}"];
  in
    lib.optionalAttrs (nginxHostNames != [] && ! isStreamProtocol upstreamProtocol) {
      "${serviceName}-${portName}" =
        {
          service = serviceName;
          inherit (portCfg) port;
          serverNames = nginxHostNames;
          upstreams = upstreams;
          inherit (portCfg) upstreamProtocol upstreamHost upstreamTlsName upstreamCaCertificate;
          rootRedirect = portCfg.rootRedirect or null;
          rateLimit = resolveRateLimit (portCfg.rateLimit or null);
          proxyBufferSize = portCfg.proxyBufferSize or null;
          proxyBuffering = portCfg.proxyBuffering or null;
          proxyReadTimeout = portCfg.proxyReadTimeout or null;
          proxySendTimeout = portCfg.proxySendTimeout or null;
          clientMaxBodySize = portCfg.clientMaxBodySize or null;
          proxyCookiePath = portCfg.proxyCookiePath or null;
          proxyRedirects = portCfg.proxyRedirects or [];
          responseHeaders = portCfg.responseHeaders or [];
          requestHeaders = portCfg.requestHeaders or [];
          proxyMethod = portCfg.proxyMethod or null;
          proxyPassRequestBody = portCfg.proxyPassRequestBody or null;
          proxySetBody = portCfg.proxySetBody or null;
          proxyRewritePath = portCfg.proxyRewritePath or null;
          errorRedirects = portCfg.errorRedirects or [];
          authRequest = portCfg.authRequest or null;
        }
        // upstreamHeaderFlags portCfg;
    };

  sanitizeName = value:
    builtins.replaceStrings
    [
      "."
      "/"
      "*"
      ":"
      " "
    ]
    [
      "_"
      "_"
      "_"
      "_"
      "_"
    ]
    value;

  sanitizeVariableName = value:
    builtins.replaceStrings ["-"] ["_"] (sanitizeName value);

  sanitizeRouteNamePart = value: let
    normalizedValue = lib.removePrefix "/" value;
    withoutLeadingDot = lib.removePrefix "." normalizedValue;
  in
    builtins.replaceStrings ["/" "_" "."] ["-" "-" "-"] (
      lib.strings.toLower withoutLeadingDot
    );

  mkPathRouteName = prefix: path: "${prefix}-${sanitizeRouteNamePart path}";

  normalizeRoutePath = path:
    if path == "/"
    then "/"
    else lib.removeSuffix "/" path;

  validatePlainUpstreamValue = fieldName: value:
    if lib.hasPrefix "http://" value || lib.hasPrefix "https://" value
    then throw "${fieldName} must be a plain host or host:port value without http:// or https://: ${value}"
    else if lib.hasInfix "/" value
    then throw "${fieldName} must not include a path component: ${value}"
    else value;

  validateTlsNameValue = fieldName: value:
    if value == ""
    then throw "${fieldName} must not be an empty string; use \"auto\" or null."
    else if lib.hasPrefix "http://" value || lib.hasPrefix "https://" value
    then throw "${fieldName} must be a plain hostname without http:// or https://: ${value}"
    else if lib.hasInfix "/" value
    then throw "${fieldName} must not include a path component: ${value}"
    else if lib.hasInfix ":" value
    then throw "${fieldName} must be a hostname without a port: ${value}"
    else value;

  resolveUpstreamTlsName = {
    upstreamProtocol,
    upstreamHost,
    upstreamTlsName,
  }:
    if upstreamProtocol != "https" || upstreamTlsName == null
    then null
    else if upstreamTlsName == "auto"
    then
      if upstreamHost == null
      then null
      else validateTlsNameValue "upstreamTlsName derived from upstreamHost" upstreamHost
    else validateTlsNameValue "upstreamTlsName" upstreamTlsName;

  normalizeUpstreamPathPrefix = value:
    if value == null
    then null
    else let
      normalized =
        if value == "/"
        then null
        else if lib.hasPrefix "/" value
        then lib.removeSuffix "/" value
        else lib.removeSuffix "/" "/${value}";
    in
      normalized;

  mkDynamicRoutes = {defaultHost ? "localhost"}: serviceName: portName: portCfg:
    lib.listToAttrs
    (map
      (route: let
        normalizedPath = normalizeRoutePath route.path;
        routeName = "${serviceName}-${portName}-${sanitizeName route.serverName}-${sanitizeName normalizedPath}";
        upstreams =
          if (portCfg.upstreams or null) != null
          then portCfg.upstreams
          else ["${defaultHost}:${toString portCfg.port}"];
        routeRateLimit =
          if route.rateLimit != null
          then route.rateLimit
          else portCfg.rateLimit or null;
      in
        assert lib.hasPrefix "/" normalizedPath;
        assert normalizedPath != "/"; {
          name = routeName;
          value =
            {
              service = serviceName;
              mode = "upstream";
              serverName = route.serverName;
              path = normalizedPath;
              location = route.location or null;
              inherit (portCfg) port;
              upstreams = upstreams;
              inherit (portCfg) upstreamProtocol upstreamHost upstreamTlsName upstreamCaCertificate;
              prependPath = null;
              stripPath = route.stripPath;
              rateLimit = resolveRateLimit routeRateLimit;
              proxyBufferSize = route.proxyBufferSize or (portCfg.proxyBufferSize or null);
              proxyBuffering = route.proxyBuffering or (portCfg.proxyBuffering or null);
              proxyReadTimeout = route.proxyReadTimeout or (portCfg.proxyReadTimeout or null);
              proxySendTimeout = route.proxySendTimeout or (portCfg.proxySendTimeout or null);
              proxyRequestBuffering = route.proxyRequestBuffering or null;
              clientMaxBodySize = route.clientMaxBodySize or (portCfg.clientMaxBodySize or null);
              proxyCookiePath = route.proxyCookiePath or null;
              proxyRedirects = route.proxyRedirects or [];
              responseHeaders = route.responseHeaders or (portCfg.responseHeaders or []);
              authRequest = route.authRequest or (portCfg.authRequest or null);
            }
            // upstreamHeaderFlags route;
        })
      (portCfg.nginxRoutes or []));

  mkUpstreamBlock = name: upstreams:
    lib.concatStrings
    [
      "upstream ${name} {\n"
      "    ${lib.concatMapStringsSep "\n    " (s: "server ${validatePlainUpstreamValue "nginx upstream server" s};") upstreams}\n"
      "}\n"
    ];

  mkStreamUpstreamBlock = name: upstreams:
    lib.concatStrings
    [
      "upstream ${name} {\n"
      "    ${lib.concatMapStringsSep "\n    " (s: "server ${validatePlainUpstreamValue "nginx stream upstream server" s};") upstreams}\n"
      "}\n"
    ];

  streamTimeoutLines = proxy:
    lib.optionals ((proxy.proxyConnectTimeout or null) != null) [
      "    proxy_connect_timeout ${proxy.proxyConnectTimeout};"
    ]
    ++ lib.optionals ((proxy.proxyTimeout or null) != null) [
      "    proxy_timeout ${proxy.proxyTimeout};"
    ];

  mkStreamProxyServer = name: proxy: let
    listenProtocolSuffix =
      if proxy.protocol == "udp"
      then " udp"
      else "";
    proxyPassTarget = "stream_${sanitizeVariableName name}";
  in
    builtins.concatStringsSep "\n" ([
        "server {"
        "    listen ${toString proxy.listenPort}${listenProtocolSuffix};"
        "    proxy_pass ${proxyPassTarget};"
      ]
      ++ streamTimeoutLines proxy
      ++ [
        "}"
        ""
      ]);

  streamListenKey = proxy: "${proxy.protocol}-${toString proxy.listenPort}";

  streamListenVariableName = key: "$stream_upstream_${sanitizeVariableName key}";

  groupStreamProxiesByListen = streamProxies:
    builtins.foldl'
    (
      acc: name: let
        proxy = streamProxies.${name};
        key = streamListenKey proxy;
        entry = proxy // {name = name;};
      in
        acc
        // {
          ${key} = (acc.${key} or []) ++ [entry];
        }
    )
    {}
    (builtins.attrNames streamProxies);

  mkNamedStreamProxyServer = listenKey: proxies: let
    firstProxy = builtins.head proxies;
    listenProtocolSuffix =
      if firstProxy.protocol == "udp"
      then " udp"
      else "";
    namedProxies = builtins.filter (proxy: proxy.serverNames != []) proxies;
    defaultProxy =
      builtins.head
      ((builtins.filter (proxy: proxy.serverNames == []) proxies) ++ [firstProxy]);
    upstreamName = proxy: "stream_${sanitizeVariableName proxy.name}";
    mapEntries =
      lib.concatMapStringsSep "\n"
      (proxy:
        lib.concatMapStringsSep "\n"
        (serverName: "    ${serverName} ${upstreamName proxy};")
        proxy.serverNames)
      namedProxies;
    mapBlock = ''
      map $ssl_preread_server_name ${streamListenVariableName listenKey} {
      ${mapEntries}
          default ${upstreamName defaultProxy};
      }
    '';
  in
    if firstProxy.protocol == "udp"
    then throw "nginx stream listener ${listenKey} cannot use nginxHostNames because UDP has no TLS SNI preread"
    else
      mapBlock
      + builtins.concatStringsSep "\n" ([
          "server {"
          "    listen ${toString firstProxy.listenPort}${listenProtocolSuffix};"
          "    proxy_pass ${streamListenVariableName listenKey};"
          "    ssl_preread on;"
        ]
        ++ streamTimeoutLines firstProxy
        ++ [
          "}"
          ""
        ]);

  mkStreamProxyListenServer = listenKey: proxies:
    if builtins.any (proxy: proxy.serverNames != []) proxies
    then mkNamedStreamProxyServer listenKey proxies
    else if builtins.length proxies == 1
    then mkStreamProxyServer (builtins.head proxies).name (builtins.head proxies)
    else throw "nginx stream listener ${listenKey} has multiple unnamed upstreams; set nginxHostNames for SNI routing or use distinct ports";

  renderStreamProxies = streamProxies: let
    upstreamBlocks =
      lib.concatStringsSep "\n"
      (lib.mapAttrsToList
        (name: proxy:
          mkStreamUpstreamBlock "stream_${sanitizeVariableName name}" proxy.upstreams)
        streamProxies);
    servers =
      lib.concatStringsSep "\n"
      (lib.mapAttrsToList mkStreamProxyListenServer (groupStreamProxiesByListen streamProxies));
  in
    lib.concatStringsSep "\n" (builtins.filter (value: value != "") [
      upstreamBlocks
      servers
    ]);

  streamProxyFromExposedPort = name: portCfg: let
    protocols = portCfg.protocols or ["tcp"];
    upstreamProtocol = portCfg.upstreamProtocol or "http";
    upstreams =
      if (portCfg.upstreams or null) != null
      then portCfg.upstreams
      else ["localhost:${toString portCfg.port}"];
  in
    if builtins.length protocols != 1
    then throw "nginx stream proxy exposed port ${name} must declare exactly one protocol"
    else if builtins.head protocols != upstreamProtocol
    then throw "nginx stream proxy exposed port ${name} has protocols = [\"${builtins.head protocols}\"] but upstreamProtocol = \"${upstreamProtocol}\""
    else {
      listenPort = portCfg.port;
      protocol = upstreamProtocol;
      upstreams = upstreams;
      serverNames = portCfg.nginxHostNames or [];
      proxyConnectTimeout = portCfg.proxyConnectTimeout or null;
      proxyTimeout = portCfg.proxyTimeout or null;
    };

  streamProxiesFromExposedPorts = exposedPorts:
    lib.mapAttrs
    streamProxyFromExposedPort
    (lib.filterAttrs (_: portCfg: isStreamProtocol (portCfg.upstreamProtocol or "http")) exposedPorts);

  renderStreamProxiesFromExposedPorts = exposedPorts:
    renderStreamProxies (streamProxiesFromExposedPorts exposedPorts);

  streamPortMappings = streamProxies:
    lib.concatMap
    (protocol:
      map
      (port:
        if protocol == "udp"
        then "${toString port}:${toString port}/udp"
        else "${toString port}:${toString port}")
      (streamProxyPortsForProtocol protocol streamProxies))
    [
      "tcp"
      "udp"
    ];

  streamProxyPortsForProtocol = protocol: streamProxies:
    lib.unique (
      map
      (proxy: proxy.listenPort)
      (builtins.filter (proxy: proxy.protocol == protocol) (builtins.attrValues streamProxies))
    );

  streamProxyDnatInputRules = streamProxies:
    lib.concatStringsSep "\n"
    (lib.concatMap
      (protocol: let
        ports = streamProxyPortsForProtocol protocol streamProxies;
      in
        lib.optional (ports != [])
        "ct status dnat ${protocol} dport { ${lib.concatMapStringsSep ", " toString ports} } accept")
      [
        "tcp"
        "udp"
      ]);

  streamPortMappingsFromExposedPorts = exposedPorts:
    streamPortMappings (streamProxiesFromExposedPorts exposedPorts);

  streamProxyDnatInputRulesFromExposedPorts = exposedPorts:
    streamProxyDnatInputRules (streamProxiesFromExposedPorts exposedPorts);

  ipv6HextetPattern = "[0-9A-Fa-f]{1,4}";
  ipv4AddressPattern = "[0-9]{1,3}(?:\\.[0-9]{1,3}){3}";
  clientAddrPrefixKeyVarName = "$client_addr_prefix_key";
  mkClientAddrPrefixKeyMap = let
    h = ipv6HextetPattern;
  in ''
    map $remote_addr ${clientAddrPrefixKeyVarName} {
        default "";
        "~^${ipv4AddressPattern}$" "";
        "~^(${h}):(${h}):(${h}):(${h})(?::|$)" $1:$2:$3:$4;
        "~^(${h}):(${h}):(${h})::" $1:$2:$3:0;
        "~^(${h}):(${h})::(${h}):${h}:${h}:${h}:${h}$" $1:$2:0:$3;
        "~^(${h}):(${h})::" $1:$2:0:0;
        "~^(${h})::(${h}):(${h}):${h}:${h}:${h}:${h}$" $1:0:$2:$3;
        "~^(${h})::(${h}):${h}:${h}:${h}:${h}$" $1:0:0:$2;
        "~^(${h})::" $1:0:0:0;
        "~^::(${h}):(${h}):(${h}):${h}:${h}:${h}:${h}$" 0:$1:$2:$3;
        "~^::(${h}):(${h}):${h}:${h}:${h}:${h}$" 0:0:$1:$2;
        "~^::(${h}):${h}:${h}:${h}:${h}$" 0:0:0:$1;
        "~^::(?:ffff:)?${ipv4AddressPattern}$" 0:0:0:0;
        "~^::" 0:0:0:0;
    }
  '';
  rateLimitZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit";
  rateLimitPrefixZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_prefix";
  rateLimitMinuteZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_minute";
  rateLimitMinutePrefixZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_minute_prefix";
  rateLimitQuarterHourZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_quarter_hour";
  rateLimitQuarterHourPrefixZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_quarter_hour_prefix";
  rateLimitHourZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_hour";
  rateLimitHourPrefixZoneName = name: "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_hour_prefix";
  rateLimitBypassCidrsVarName = name: "$" + "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_bypass_cidrs";
  rateLimitTrustedProxyVarName = name: "$" + "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_trusted_proxy";
  rateLimitBypassTunnelVarName = name: "$" + "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_bypass_tunnel";
  rateLimitBypassVarName = name: "$" + "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_bypass";
  rateLimitKeyVarName = name: "$" + "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_key";
  rateLimitPrefixKeyVarName = name: "$" + "proxy_${builtins.replaceStrings ["-"] ["_"] name}_rate_limit_prefix_key";
  lanBypassCidrs = [
    "127.0.0.0/8"
    "::1/128"
    "10.0.0.0/8"
    "172.16.0.0/12"
    "192.168.0.0/16"
    "fc00::/7"
    "fe80::/10"
  ];

  effectiveBypassCidrs = rateLimit:
    lib.unique (rateLimit.bypass.cidrs ++ lib.optionals rateLimit.bypass.lan lanBypassCidrs);

  mkRateLimitBypassGeo = name: rateLimit:
    lib.concatStrings
    ([
        "geo ${rateLimitBypassCidrsVarName name} {\n"
        "    default 0;\n"
      ]
      ++ map (cidr: "    ${cidr} 1;\n") (effectiveBypassCidrs rateLimit)
      ++ ["}\n"]);

  mkRateLimitTunnelBypassMap = name: ''
    geo $realip_remote_addr ${rateLimitTrustedProxyVarName name} {
        default 0;
        127.0.0.1/32 1;
        ::1/128 1;
        10.0.0.0/8 1;
        172.16.0.0/12 1;
        192.168.0.0/16 1;
        fc00::/7 1;
        fe80::/10 1;
    }

    map "$http_cf_connecting_ip:${rateLimitTrustedProxyVarName name}" ${rateLimitBypassTunnelVarName name} {
        default 0;
        ~^.+:1$ 1;
    }
  '';

  mkRateLimitBypassMap = name: ''
    map "${rateLimitBypassCidrsVarName name}:${rateLimitBypassTunnelVarName name}" ${rateLimitBypassVarName name} {
        default 0;
        1:0 1;
        0:1 1;
        1:1 1;
    }
  '';

  mkRateLimitKeyMap = name: ''
    map ${rateLimitBypassVarName name} ${rateLimitKeyVarName name} {
        1 "";
        0 $binary_remote_addr;
    }

    map ${rateLimitBypassVarName name} ${rateLimitPrefixKeyVarName name} {
        1 "";
        0 ${clientAddrPrefixKeyVarName};
    }
  '';

  rateLimitExactKey = name: rateLimit:
    if (effectiveBypassCidrs rateLimit != []) || rateLimit.bypass.cloudflareTunnel
    then rateLimitKeyVarName name
    else "$binary_remote_addr";

  rateLimitPrefixKey = name: rateLimit:
    if (effectiveBypassCidrs rateLimit != []) || rateLimit.bypass.cloudflareTunnel
    then rateLimitPrefixKeyVarName name
    else clientAddrPrefixKeyVarName;

  rateLimitPrefixValue = value: rateLimit:
    if value == null
    then null
    else value * rateLimit.ipv6PrefixMultiplier;

  mkRateLimitZone = name: rateLimit:
    lib.concatStrings
    [
      (lib.optionalString
        (effectiveBypassCidrs rateLimit != [])
        (mkRateLimitBypassGeo name rateLimit))
      (lib.optionalString
        rateLimit.bypass.cloudflareTunnel
        (mkRateLimitTunnelBypassMap name))
      (lib.optionalString
        ((effectiveBypassCidrs rateLimit != []) || rateLimit.bypass.cloudflareTunnel)
        (mkRateLimitBypassMap name))
      (lib.optionalString
        ((effectiveBypassCidrs rateLimit != []) || rateLimit.bypass.cloudflareTunnel)
        (mkRateLimitKeyMap name))
      (lib.optionalString
        (rateLimit.requestsPerSecond != null)
        ("limit_req_zone ${rateLimitExactKey name rateLimit} zone=${rateLimitZoneName name}:10m rate=${toString rateLimit.requestsPerSecond}r/s;\n"
          + "limit_req_zone ${rateLimitPrefixKey name rateLimit} zone=${rateLimitPrefixZoneName name}:10m rate=${toString (rateLimitPrefixValue rateLimit.requestsPerSecond rateLimit)}r/s;\n\n"))
      (lib.optionalString
        (rateLimit.requestsPerMinute != null)
        ("limit_req_zone ${rateLimitExactKey name rateLimit} zone=${rateLimitMinuteZoneName name}:10m rate=${toString rateLimit.requestsPerMinute}r/m;\n"
          + "limit_req_zone ${rateLimitPrefixKey name rateLimit} zone=${rateLimitMinutePrefixZoneName name}:10m rate=${toString (rateLimitPrefixValue rateLimit.requestsPerMinute rateLimit)}r/m;\n\n"))
      (lib.optionalString
        (rateLimit.requestsPerQuarterHour != null)
        ("limit_req_zone ${rateLimitExactKey name rateLimit} zone=${rateLimitQuarterHourZoneName name}:10m rate=${toString rateLimit.requestsPerQuarterHour}r/15m;\n"
          + "limit_req_zone ${rateLimitPrefixKey name rateLimit} zone=${rateLimitQuarterHourPrefixZoneName name}:10m rate=${toString (rateLimitPrefixValue rateLimit.requestsPerQuarterHour rateLimit)}r/15m;\n\n"))
      (lib.optionalString
        (rateLimit.requestsPerHour != null)
        ("limit_req_zone ${rateLimitExactKey name rateLimit} zone=${rateLimitHourZoneName name}:10m rate=${toString rateLimit.requestsPerHour}r/h;\n"
          + "limit_req_zone ${rateLimitPrefixKey name rateLimit} zone=${rateLimitHourPrefixZoneName name}:10m rate=${toString (rateLimitPrefixValue rateLimit.requestsPerHour rateLimit)}r/h;\n\n"))
    ];

  mkRateLimitDirectives = name: rateLimit:
    lib.concatStrings
    [
      (lib.optionalString
        (rateLimit.requestsPerSecond != null)
        ("    limit_req zone=${rateLimitZoneName name} burst=${toString rateLimit.requestsPerSecondBurst} nodelay;\n"
          + "    limit_req zone=${rateLimitPrefixZoneName name} burst=${toString (rateLimitPrefixValue rateLimit.requestsPerSecondBurst rateLimit)} nodelay;\n"))
      (lib.optionalString
        (rateLimit.requestsPerMinute != null)
        ("    limit_req zone=${rateLimitMinuteZoneName name} burst=${toString rateLimit.requestsPerMinuteBurst} nodelay;\n"
          + "    limit_req zone=${rateLimitMinutePrefixZoneName name} burst=${toString (rateLimitPrefixValue rateLimit.requestsPerMinuteBurst rateLimit)} nodelay;\n"))
      (lib.optionalString
        (rateLimit.requestsPerQuarterHour != null)
        ("    limit_req zone=${rateLimitQuarterHourZoneName name} burst=${toString rateLimit.requestsPerQuarterHourBurst} nodelay;\n"
          + "    limit_req zone=${rateLimitQuarterHourPrefixZoneName name} burst=${toString (rateLimitPrefixValue rateLimit.requestsPerQuarterHourBurst rateLimit)} nodelay;\n"))
      (lib.optionalString
        (rateLimit.requestsPerHour != null)
        ("    limit_req zone=${rateLimitHourZoneName name} burst=${toString rateLimit.requestsPerHourBurst} nodelay;\n"
          + "    limit_req zone=${rateLimitHourPrefixZoneName name} burst=${toString (rateLimitPrefixValue rateLimit.requestsPerHourBurst rateLimit)} nodelay;\n"))
      "    limit_req_status ${toString rateLimit.statusCode};\n"
    ];

  browserTelemetryRateLimit = rateLimitProfiles.telemetry;
  browserTelemetryZoneName = "browser_telemetry";
  browserTelemetryEnabled = site:
    site
    != null
    && (site.analyticsLog or null) != null
    && (site.browserPageviews or []) != [];
  browserPagePattern = paths:
    "^("
    + lib.concatStringsSep "|" (map (path:
      if path == "/"
      then "/(index[.]html)?"
      else "${routeRegexEscape path}(/|/index[.]html|[.]html)?")
    paths)
    + ")$";
  browserTelemetryLocation = site: logging: let
    paths = site.browserPageviews;
    origin = site.browserTelemetryOrigin;
    # Only compact arrays of allow-listed routes and epoch seconds reach
    # the log. Avoid storing arbitrary strings from untrusted headers.
    event = ''\["(${lib.concatStringsSep "|" (map routeRegexEscape paths)})",[0-9]{10}(,"https?://[A-Za-z0-9.:[\]-]{1,253}")?(,[1-9][0-9]{0,4})?\]'';
    batch = ''^\[${event}(,${event}){0,15}\]$'';
  in ''
    location = /_telemetry/pageviews {
        ${logging.browserDirectives}
        ${lib.optionalString logging.enabled "set $request_telemetry_route /_telemetry/pageviews;"}
        add_header Cache-Control "no-store" always;
        ${locationRateLimitDirectives browserTelemetryZoneName browserTelemetryRateLimit}
        if ($request_site_match = 0) { return 421; }
        if ($request_method != POST) { return 405; }
        if (-f ${telemetry.pauseFile site.analyticsLog}) { return 503; }
        if ($http_origin != "${origin}") { return 403; }
        if ($args != "") { return 400; }
        if ($http_content_length ~ '[^0]') { return 400; }
        if ($http_transfer_encoding != "") { return 400; }
        if ($http_x_telemetry_batch !~ '^.{1,4096}$') { return 400; }
        if ($http_x_telemetry_batch !~ '${batch}') { return 400; }
        # try_files runs after preaccess (limit_req), unlike return.
        try_files "" =204;
    }
  '';

  authPrefix = auth: normalizeRoutePath (auth.prefix or "/oauth2");
  authNamespacePaths = auth:
    if (auth.provider or "oauth2-proxy") == "uauth"
    then ["/auth" "/api/auth" "/_uauth" "/internal"]
    else [(authPrefix auth)];
  staticReservedPaths = ["/api" "/auth" "/oauth2" "/_uauth" "/_telemetry" "/internal"];

  authLoginLocationName = auth:
    if (auth.provider or "oauth2-proxy") == "uauth"
    then "@uauth_login"
    else if (auth.publicOrigin or null) == null
    then "@oauth2_login_${sanitizeVariableName (authPrefix auth)}"
    else "@oauth2_login_${builtins.substring 0 24 (builtins.hashString "sha256" (authPrefix auth))}";

  authGroups = auth: lib.sort builtins.lessThan (lib.unique (auth.allowedGroups or []));

  # Rendering accepts both raw helper values and option-evaluated values. Reduce
  # each provider to its transport contract so defaults and route-local identity
  # forwarding cannot duplicate callbacks on a shared virtual host.
  canonicalAuth = auth: let
    provider = auth.provider or "oauth2-proxy";
  in
    {
      inherit provider;
      inherit (auth) upstream;
    }
    // (
      if provider == "oauth2-proxy"
      then {
        prefix = authPrefix auth;
        resolver = auth.resolver or null;
        externalScheme = auth.externalScheme or null;
        publicOrigin = auth.publicOrigin or null;
        clientMaxBodySize = auth.clientMaxBodySize or null;
        allowedGroups = authGroups auth;
      }
      else if provider == "uauth"
      then {
        publicOrigin = auth.publicOrigin or null;
        credentialIncludeFile = auth.credentialIncludeFile or null;
        policy = auth.policy or "approved";
      }
      else throw "Unsupported auth_request provider: ${provider}"
    );

  uniqueAuthBy = keyFor: values:
    builtins.attrValues (lib.foldl' (acc: value: let
      key = keyFor value;
    in
      assert lib.assertMsg (!(builtins.hasAttr key acc) || acc.${key} == value)
      "Conflicting authentication providers for nginx endpoint ${key}";
        acc // {${key} = value;}) {}
    values);

  authCheckPath = auth:
    if (auth.provider or "oauth2-proxy") == "uauth"
    then "/_uauth/authorize-${auth.policy or "approved"}"
    else let
      groups = authGroups auth;
      suffix =
        lib.optionalString (groups != [])
        "-${builtins.substring 0 12 (builtins.hashString "sha256" (builtins.toJSON groups))}";
    in "${authPrefix auth}/auth${suffix}";

  cacheHeaders = ["cache-control" "expires" "pragma" "surrogate-control" "cdn-cache-control" "cloudflare-cdn-cache-control"];
  hideUpstreamCacheHeaders = lib.concatMapStringsSep "\n" (header: "proxy_hide_header ${header};") cacheHeaders + "\n";

  # Keep the browser authority separate from the socket used for proxy_pass.
  oauthScheme = auth:
    if (auth.externalScheme or null) == null
    then "$scheme"
    else auth.externalScheme;
  oauthHeaders = serverName: auth: {check ? false}: let
    origin = httpsOrigin (auth.publicOrigin or null);
    scheme =
      if origin != null
      then "https"
      else oauthScheme auth;
    host =
      if origin == null
      then "$host"
      else if httpsOrigin ("https://" + serverName) != null
      then serverName
      else origin.host;
    port =
      if origin == null
      then null
      else origin.port;
    authority = host + lib.optionalString (port != null) ":${port}";
    forwardedPort =
      if port == null
      then "443"
      else port;
    forwardRequest = origin != null || !check;
  in
    assert lib.assertMsg ((auth.publicOrigin or null) == null || origin != null)
    "authRequest.publicOrigin must be a canonical HTTPS origin."; ''
      proxy_set_header Host ${authority};
      proxy_set_header X-Real-IP $remote_addr;
      ${lib.optionalString forwardRequest "proxy_set_header X-Scheme ${scheme};"}
      proxy_set_header X-Forwarded-Host ${authority};
      proxy_set_header X-Forwarded-Proto ${scheme};
      ${lib.optionalString (origin != null) "proxy_set_header X-Forwarded-Port ${forwardedPort};"}
      proxy_set_header X-Forwarded-Uri $request_uri;
      ${lib.optionalString forwardRequest "proxy_set_header X-Auth-Request-Redirect ${scheme}://${authority}$request_uri;"}
    '';

  # nginx checks the original Content-Length on internal auth subrequests,
  # even though their bodies never reach the provider. The public route owns
  # the limit unless the operator explicitly sets a stricter auth limit.
  authBodyLimit = auth:
    if (auth.clientMaxBodySize or null) == null
    then "0"
    else auth.clientMaxBodySize;
  mkGroupAuthLocation = serverName: auth: let
    groups = authGroups auth;
    prefix = authPrefix auth;
    upstream = validatePlainUpstreamValue "authRequest.upstream" auth.upstream;
    groupQuery = lib.strings.escapeURL (lib.concatStringsSep "," groups);
    dynamic = (auth.resolver or null) != null;
    target =
      if dynamic
      then "$group_auth_upstream"
      else upstream;
  in
    assert builtins.all (group: builtins.match "[a-zA-Z0-9_@.:-]+" group != null) groups;
      lib.optionalString (groups != []) ''
        location = ${authCheckPath auth} {
            internal;
            access_log off;
            client_max_body_size ${authBodyLimit auth};
            ${lib.optionalString dynamic "resolver ${auth.resolver};"}
            ${lib.optionalString dynamic "set $group_auth_upstream ${upstream};"}
            proxy_pass http://${target}${prefix}/auth?allowed_groups=${groupQuery};
            proxy_pass_request_body off;
            proxy_set_header Content-Length "";
            ${oauthHeaders serverName auth {check = true;}}
        }
      '';

  uauth = import ./uauth.nix {
    inherit lib validatePlainUpstreamValue mkLocationSecurityHeaderIncludes httpsOrigin hideUpstreamCacheHeaders;
  };

  mkOauth2ProxyAuthLocations = serverName: auth: let
    prefix = authPrefix auth;
    website = (auth.publicOrigin or null) != null;
    loginLocationName = authLoginLocationName auth;
    upstream = validatePlainUpstreamValue "authRequest.upstream" auth.upstream;
    dynamicUpstream = (auth.resolver or null) != null;
    authSecurityHeaderDirectives = mkLocationSecurityHeaderIncludes {
      useUpstreamCsp = true;
    };
    resolverDirective = lib.optionalString dynamicUpstream ''
      resolver ${auth.resolver};
      set $auth_request_upstream ${upstream};
    '';
    proxyPassTarget =
      if dynamicUpstream
      then "$auth_request_upstream"
      else upstream;
    proxy = options: ''
      ${resolverDirective}proxy_pass http://${proxyPassTarget};
      ${oauthHeaders serverName auth options}
    '';
    publicResponse =
      authSecurityHeaderDirectives
      + lib.optionalString website ''
        ${hideUpstreamCacheHeaders}
        add_header Cache-Control "private, no-store" always;
      '';
    # A website owns its browser origin and sends the complete original URL in
    # a header, preserving query parameters across the sign-in request.
    login =
      if website
      then ''
        ${publicResponse}
        ${proxy {}}
        proxy_method GET;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        rewrite ^ ${prefix}/sign_in? break;
      ''
      else "return 302 ${oauthScheme auth}://$host${prefix}/sign_in?rd=${oauthScheme auth}://$host$request_uri;";
  in ''
        location ${lib.optionalString website "^~ "}${prefix}/ {
            ${lib.optionalString website "access_log off;"}
            ${publicResponse}
            ${proxy {}}
        }

        location = ${prefix}/auth {
            internal;
            ${lib.optionalString website "access_log off;"}
            ${lib.optionalString (website || (auth.clientMaxBodySize or null) != null) "client_max_body_size ${authBodyLimit auth};"}
    ${authSecurityHeaderDirectives}
            ${proxy {check = true;}}
            proxy_set_header Content-Length "";
            proxy_pass_request_body off;
        }

        location ${loginLocationName} {
            if ($oauth2_login_redirect_allowed = 0) { return 401; }
            ${login}
        }

  '';

  identityHeaders = {
    X-Auth-Request-User = "user";
    X-Auth-Request-Email = "email";
    X-Auth-Request-Groups = "groups";
    X-Auth-Request-Preferred-Username = "preferred_username";
    X-Forwarded-User = "user";
    X-Forwarded-Email = "email";
    X-Forwarded-Groups = "groups";
  };
  identityHeaderDirectives = auth: let
    forward = auth != null && (auth.provider or "oauth2-proxy") == "oauth2-proxy" && (auth.passHeaders or true);
  in
    lib.optionalString forward (lib.concatMapStringsSep "\n" (field: "auth_request_set $auth_request_${field} $upstream_http_x_auth_request_${field};")
      (lib.unique (builtins.attrValues identityHeaders)))
    + "\n"
    + lib.concatStrings (lib.mapAttrsToList (
        name: field:
          "proxy_set_header ${name} "
          + (
            if forward
            then "$auth_request_${field}"
            else "\"\""
          )
          + ";\n"
      )
      identityHeaders);
  mkAuthRequestDirectives = auth:
    if auth == null
    then ""
    else ''
      auth_request ${authCheckPath auth};
      error_page 401 = ${authLoginLocationName auth};
      auth_request_set $auth_request_cookie $upstream_http_set_cookie;
      add_header Set-Cookie $auth_request_cookie always;
      ${lib.optionalString ((auth.passHeaders or true) || (auth.publicOrigin or null) != null || (auth.provider or null) == "uauth") (identityHeaderDirectives auth)}
    '';

  locationRateLimitDirectives = name: rateLimit:
    lib.concatStrings
    (map
      (line: "        ${line}\n")
      (lib.filter (line: line != "") (lib.splitString "\n" (mkRateLimitDirectives name rateLimit))));

  renderRateLimitZones = vhosts:
    lib.concatStringsSep "\n"
    (lib.mapAttrsToList
      (name: vhost:
        if vhost.rateLimit != null
        then mkRateLimitZone name vhost.rateLimit
        else "")
      vhosts);

  requestTelemetryRoute = telemetry.route;

  locationProxyPassDirectives = name: route: let
    routeRateLimit = route.rateLimit or null;
    routeUpstreamHost = route.upstreamHost or null;
    routeUpstreamProtocol = route.upstreamProtocol or "http";
    routeUpstreamTlsName = route.upstreamTlsName or "auto";
    routeUpstreamCaCertificate = route.upstreamCaCertificate or null;
    routeResolver = route.resolver or null;
    dynamicUpstream = routeResolver != null;
    dynamicUpstreamValue =
      if dynamicUpstream
      then
        if builtins.length route.upstreams != 1
        then throw "nginx route ${name} with resolver must define exactly one upstream"
        else validatePlainUpstreamValue "nginx route dynamic upstream" (builtins.head route.upstreams)
      else null;
    dynamicUpstreamVariable = "$route_upstream_${sanitizeVariableName name}";
    resolverDirective = lib.optionalString dynamicUpstream ''
      resolver ${routeResolver};
      set ${dynamicUpstreamVariable} ${dynamicUpstreamValue};
    '';
    proxyPassTarget =
      if dynamicUpstream
      then dynamicUpstreamVariable
      else name;
    routePrependPath = route.prependPath or null;
    routeStripPath = route.stripPath or false;
    rateLimitEnabled = routeRateLimit != null && routeRateLimit.enable;
    rateLimitDirectives =
      lib.optionalString rateLimitEnabled (locationRateLimitDirectives name routeRateLimit);
    auth = route.authRequest or null;
    protected = auth != null && (websiteMount || (auth.publicOrigin or null) != null || (auth.provider or null) == "uauth");
    websiteMount = route.websiteMount or false;
    filterCookies = websiteMount || (route.uauthBoundary or false) || (auth.provider or null) == "uauth";
    responseHeaders =
      if protected
      then
        builtins.filter (header: !(builtins.elem (lib.toLower header.name) cacheHeaders)) (route.responseHeaders or [])
        ++ [
          {
            name = "Cache-Control";
            value = "\"private, no-store\"";
          }
        ]
      else route.responseHeaders or [];
    securityHeaderDirectives = mkLocationSecurityHeaderIncludes (route // {inherit responseHeaders;});
    authRequestDirectives =
      mkAuthRequestDirectives auth
      + lib.optionalString (!protected && websiteMount) (identityHeaderDirectives null);
    proxyBufferSize = route.proxyBufferSize or null;
    proxyBuffering = route.proxyBuffering or null;
    proxyBufferDirectives =
      lib.optionalString (proxyBufferSize != null)
      "        proxy_buffer_size ${proxyBufferSize};\n"
      + lib.optionalString (proxyBuffering != null)
      "        proxy_buffering ${
        if proxyBuffering
        then "on"
        else "off"
      };\n";
    proxyReadTimeout = route.proxyReadTimeout or null;
    proxySendTimeout = route.proxySendTimeout or null;
    proxyRequestBuffering = route.proxyRequestBuffering or null;
    proxyPassRequestBody = route.proxyPassRequestBody or null;
    proxyMethod = route.proxyMethod or null;
    proxySetBody = route.proxySetBody or null;
    proxyRewritePath = route.proxyRewritePath or null;
    errorRedirects = route.errorRedirects or [];
    proxyTimeoutDirectives =
      lib.optionalString (proxyReadTimeout != null)
      "        proxy_read_timeout ${proxyReadTimeout};\n"
      + lib.optionalString (proxySendTimeout != null)
      "        proxy_send_timeout ${proxySendTimeout};\n";
    proxyRequestBufferingDirective =
      lib.optionalString (proxyRequestBuffering != null)
      "        proxy_request_buffering ${
        if proxyRequestBuffering
        then "on"
        else "off"
      };\n";
    proxyPassRequestBodyDirective =
      lib.optionalString (proxyPassRequestBody != null)
      "        proxy_pass_request_body ${
        if proxyPassRequestBody
        then "on"
        else "off"
      };\n";
    proxyMethodDirective =
      lib.optionalString (proxyMethod != null)
      "        proxy_method ${proxyMethod};\n";
    proxySetBodyDirective =
      lib.optionalString (proxySetBody != null)
      "        proxy_set_body ${proxySetBody};\n";
    clientMaxBodySize = route.clientMaxBodySize or null;
    clientBodyDirectives =
      lib.optionalString (clientMaxBodySize != null)
      "        client_max_body_size ${clientMaxBodySize};\n";
    basePath = normalizeRoutePath route.path;
    prefixPath =
      if basePath == "/"
      then "/"
      else "${basePath}/";
    proxyCookiePath = route.proxyCookiePath or null;
    effectiveProxyCookiePath =
      if proxyCookiePath == null
      then prefixPath
      else proxyCookiePath;
    redirectTarget =
      if basePath == "/"
      then "$1"
      else "${basePath}$1";
    normalizedUpstreamHost =
      if routeUpstreamHost != null
      then validatePlainUpstreamValue "upstreamHost" routeUpstreamHost
      else null;
    effectiveUpstreamTlsName = resolveUpstreamTlsName {
      upstreamProtocol = routeUpstreamProtocol;
      upstreamHost = normalizedUpstreamHost;
      upstreamTlsName = routeUpstreamTlsName;
    };
    effectiveUpstreamPathPrefix =
      normalizeUpstreamPathPrefix
      routePrependPath;
    prefixedBasePath =
      if effectiveUpstreamPathPrefix == null
      then basePath
      else if basePath == "/"
      then effectiveUpstreamPathPrefix
      else "${effectiveUpstreamPathPrefix}${basePath}";
    prependRedirectDirective =
      lib.optionalString (effectiveUpstreamPathPrefix != null)
      "            proxy_redirect ~^${routeRegexEscape effectiveUpstreamPathPrefix}(/.*)?$ ${redirectTarget};\n";
    defaultRedirectDirective = "            proxy_redirect ~^(/.*)$ ${redirectTarget};\n";
    proxyRedirectDirectives = lib.concatMapStringsSep "" (redirect: ''
      proxy_redirect ${redirect.from} ${redirect.to};
    '') (route.proxyRedirects or []);
    responseHeaderDirectives =
      lib.concatMapStringsSep "" (header: "        add_header ${header.name} ${header.value} always;\n") responseHeaders
      + lib.optionalString protected hideUpstreamCacheHeaders;
    requestHeaderDirectives =
      lib.concatMapStringsSep "" (header: "        proxy_set_header ${header.name} ${header.value};\n")
      (builtins.filter (header:
        !(filterCookies && lib.toLower header.name == "cookie")
        && (!(protected || websiteMount)
          || !(builtins.elem (lib.toLower header.name) (map lib.toLower (builtins.attrNames identityHeaders)))))
      (route.requestHeaders or []));
    proxyRewritePathDirective =
      lib.optionalString (proxyRewritePath != null)
      "        rewrite ^.*$ ${proxyRewritePath} break;\n";
    errorRedirectDirectives = lib.optionalString (errorRedirects != []) (
      "        proxy_intercept_errors on;\n"
      + lib.concatMapStringsSep "" (redirect: "        error_page ${toString redirect.status} =${toString (redirect.redirectStatus or 307)} ${redirect.target};\n") errorRedirects
    );
    exactRewriteDirective =
      if basePath != "/" && !routeStripPath && effectiveUpstreamPathPrefix != null
      then "        rewrite ^${routeRegexEscape basePath}$ ${prefixedBasePath} break;\n"
      else "";
    rewriteDirective =
      if basePath == "/"
      then lib.optionalString (effectiveUpstreamPathPrefix != null) "        rewrite ^/(.*)$ ${effectiveUpstreamPathPrefix}/$1 break;\n"
      else if routeStripPath
      then "        rewrite ^${routeRegexEscape prefixPath}(.*)$ ${
        if effectiveUpstreamPathPrefix == null
        then ""
        else effectiveUpstreamPathPrefix
      }/$1 break;\n"
      else lib.optionalString (effectiveUpstreamPathPrefix != null) "        rewrite ^${routeRegexEscape prefixPath}(.*)$ ${prefixedBasePath}/$1 break;\n";
    hostHeaderDirective =
      if normalizedUpstreamHost != null
      then "proxy_set_header Host ${normalizedUpstreamHost};"
      else "proxy_set_header Host $host;";
    forwardedHeaderDirectives = ''
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection $connection_upgrade;
      proxy_set_header X-Forwarded-Host $forwarded_host_effective;
      proxy_set_header X-Forwarded-Proto $forwarded_proto_effective;
      proxy_set_header X-Forwarded-Port $forwarded_port_effective;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header CF-Connecting-IP $remote_addr;
    '';
    upstreamTlsDirectives = lib.optionalString (effectiveUpstreamTlsName != null) ''
      proxy_ssl_server_name on;
      proxy_ssl_name ${effectiveUpstreamTlsName};
    '';
    upstreamTlsVerifyDirectives = lib.optionalString (routeUpstreamProtocol == "https" && routeUpstreamCaCertificate != null) ''
      proxy_ssl_verify on;
      proxy_ssl_verify_depth 3;
      proxy_ssl_trusted_certificate ${routeUpstreamCaCertificate};
    '';
    htmlRewriteDirectives =
      lib.optionalString (basePath != "/") (routeHtmlRewriteDirectives route effectiveUpstreamPathPrefix);
    forwardedPrefixDirective =
      lib.optionalString (basePath != "/")
      "            proxy_set_header X-Forwarded-Prefix ${prefixPath};\n";
    # Hosting mounts forward the full public path. Only translated ingress
    # routes need prefix, HTML, cookie-path and redirect adaptation.
    mountDirectives =
      if websiteMount
      then ''
        proxy_redirect off;
        proxy_cookie_path off;
        proxy_set_header X-Forwarded-Prefix "";
      ''
      else ''
        proxy_cookie_path / ${effectiveProxyCookiePath};
        ${proxyRedirectDirectives}${prependRedirectDirective}${defaultRedirectDirective}${forwardedPrefixDirective}
        ${htmlRewriteDirectives}
      '';
  in ''
      ${requestTelemetryRoute route}${rateLimitDirectives}${securityHeaderDirectives}${responseHeaderDirectives}${proxyBufferDirectives}${proxyTimeoutDirectives}${proxyRequestBufferingDirective}${proxyPassRequestBodyDirective}${proxyMethodDirective}${proxySetBodyDirective}${errorRedirectDirectives}${clientBodyDirectives}${authRequestDirectives}        ${lib.optionalString (!websiteMount) ''proxy_set_header Accept-Encoding "";''}
                ${hostHeaderDirective}
                ${lib.optionalString filterCookies "proxy_set_header Cookie $uauth_application_cookie;"}
    ${requestHeaderDirectives}
                ${forwardedHeaderDirectives}
    ${upstreamTlsDirectives}${upstreamTlsVerifyDirectives}            proxy_http_version 1.1;
                ${mountDirectives}
    ${resolverDirective}${proxyRewritePathDirective}${exactRewriteDirective}${rewriteDirective}        proxy_pass ${routeUpstreamProtocol}://${proxyPassTarget};
  '';

  mkProxyRootLocation = name: proxy: let
    rootRoute =
      {
        path = "/";
        requestTelemetry = proxy.requestTelemetry or false;
        uauthBoundary = proxy.uauthBoundary or false;
        stripPath = false;
        upstreamProtocol = proxy.upstreamProtocol or "http";
        upstreamHost = proxy.upstreamHost or null;
        upstreamTlsName = proxy.upstreamTlsName or "auto";
        upstreamCaCertificate = proxy.upstreamCaCertificate or null;
        prependPath = proxy.prependPath or null;
        rateLimit = proxy.rateLimit or null;
        proxyBufferSize = proxy.proxyBufferSize or null;
        proxyBuffering = proxy.proxyBuffering or null;
        proxyReadTimeout = proxy.proxyReadTimeout or null;
        proxySendTimeout = proxy.proxySendTimeout or null;
        clientMaxBodySize = proxy.clientMaxBodySize or null;
        proxyCookiePath = proxy.proxyCookiePath or null;
        proxyRedirects = proxy.proxyRedirects or [];
        responseHeaders = proxy.responseHeaders or [];
        requestHeaders = proxy.requestHeaders or [];
        proxyMethod = proxy.proxyMethod or null;
        proxyPassRequestBody = proxy.proxyPassRequestBody or null;
        proxySetBody = proxy.proxySetBody or null;
        proxyRewritePath = proxy.proxyRewritePath or null;
        errorRedirects = proxy.errorRedirects or [];
        authRequest = proxy.authRequest or null;
      }
      // upstreamHeaderFlags proxy;
    rootRedirect = proxy.rootRedirect or null;
    rootRedirectBlock = lib.optionalString (rootRedirect != null) ''
      location = / {
          return ${toString rootRedirect.status} ${rootRedirect.path}$is_args$args;
      }

    '';
  in ''
    ${rootRedirectBlock}
            location / {
    ${locationProxyPassDirectives name rootRoute}        }
  '';

  routeRegexEscape = value:
    builtins.replaceStrings
    [
      "\\"
      "."
      "+"
      "*"
      "?"
      "^"
      "$"
      "("
      ")"
      "["
      "]"
      "{"
      "}"
      "|"
    ]
    [
      "\\\\"
      "\\."
      "\\+"
      "\\*"
      "\\?"
      "\\^"
      "\\$"
      "\\("
      "\\)"
      "\\["
      "\\]"
      "\\{"
      "\\}"
      "\\|"
    ]
    value;

  routePrefixPath = route: let
    normalizedPath = normalizeRoutePath route.path;
  in
    if normalizedPath == "/"
    then "/"
    else "${normalizedPath}/";

  routeHtmlRewriteDirectives = route: prependPathPrefix: let
    prefixPath = routePrefixPath route;
    prependRewriteDirectives = lib.optionalString (prependPathPrefix != null) ''
      sub_filter 'href="${prependPathPrefix}/' 'href="${prefixPath}';
      sub_filter 'src="${prependPathPrefix}/' 'src="${prefixPath}';
      sub_filter 'action="${prependPathPrefix}/' 'action="${prefixPath}';
      sub_filter 'content="${prependPathPrefix}/' 'content="${prefixPath}';
      sub_filter 'url(${prependPathPrefix}/' 'url(${prefixPath}';
    '';
  in ''
    sub_filter_once off;
    sub_filter_types text/html;
    ${prependRewriteDirectives}sub_filter 'href="/' 'href="${prefixPath}';
    sub_filter 'src="/' 'src="${prefixPath}';
    sub_filter 'action="/' 'action="${prefixPath}';
    sub_filter 'content="/' 'content="${prefixPath}';
    sub_filter 'url(/' 'url(${prefixPath}';
  '';

  mkProxyRouteLocation = name: route: let
    basePath = normalizeRoutePath route.path;
    explicitLocation = route.location or null;
    routeStripPath = route.stripPath or false;
    prefixPath =
      if basePath == "/"
      then "/"
      else "${basePath}/";
    exactLocation =
      if basePath == "/"
      then ""
      else if routeStripPath
      then ''
        location = ${basePath} {
            return 307 ${prefixPath}$is_args$args;
        }
      ''
      else ''
                    location = ${basePath} {
        ${locationProxyPassDirectives name route}            }
      '';
    prefixLocation =
      if basePath == "/"
      then ''
                    location / {
        ${locationProxyPassDirectives name route}            }
      ''
      else ''
                    location ^~ ${prefixPath} {
        ${locationProxyPassDirectives name route}            }
      '';
  in
    if explicitLocation != null
    then ''
                  location ${explicitLocation} {
      ${locationProxyPassDirectives name route}          }
    ''
    else exactLocation + prefixLocation;

  staticResponseDirectives = site: let
    auth = site.authRequest or null;
    cache =
      if auth != null
      then "private, no-store"
      else site.cacheControl or null;
  in
    mkLocationSecurityHeaderIncludes {
      responseHeaders = lib.optional (auth != null || cache != null) "Cache-Control";
    }
    + lib.optionalString (cache != null) ''
      add_header Cache-Control "${cache}" always;
    '';

  staticPolicyDirectives = site:
    staticResponseDirectives site
    + mkAuthRequestDirectives (
      if (site.authRequest or null) == null
      then null
      else site.authRequest // {passHeaders = false;}
    );

  hasStaticPathPolicy = site: (site.authRequest or null) != null || (site.reservedPaths or []) != [];

  staticSiteLocation = name: site: rateLimit: logging: reservedPattern: let
    policy = staticPolicyDirectives site;
    notFoundPage = site.notFoundPage or null;
    documentError = lib.optionalString (notFoundPage != null) ''
      error_page 404 =404 @static_not_found;
    '';
    # Only misses in the root static location enter here, after its access check.
    notFoundLocation = lib.optionalString (notFoundPage != null) ''
      location @static_not_found {
          if ($request_method !~ "^(GET|HEAD)$") { return 404; }
          if ($uri ~ "${reservedPattern}") { return 404; }
          if ($uri ~* "[.](?!html?$)[^./]+$") { return 404; }
          ${staticResponseDirectives site}
          try_files /${notFoundPage} =404;
      }
    '';
    fallbackGuard = lib.optionalString (site.singlePageApp && hasStaticPathPolicy site) ''
      if ($uri ~ "${reservedPattern}") { return 404; }
    '';
    redirects = lib.concatMapStringsSep "\n" (redirect:
      assert builtins.match "/[a-zA-Z0-9_./-]*" redirect.from != null;
      assert builtins.match "(/[a-zA-Z0-9_./-]*|https://[a-zA-Z0-9_./:-]+)" redirect.to != null;
      assert !(lib.hasPrefix "//" redirect.to);
      assert builtins.elem (redirect.status or 308) [301 302 303 307 308]; ''
        location = ${redirect.from} {
            return ${toString (redirect.status or 308)} ${redirect.to}$is_args$args;
        }
      '') (site.redirects or []);
    rateLimitDirectives =
      logging.staticDirectives
      + policy
      + lib.optionalString (rateLimit != null) (locationRateLimitDirectives name rateLimit);
    staticAssetLocation = lib.optionalString site.singlePageApp ''
            location ~ \.[^/]+$ {
      ${rateLimitDirectives}${fallbackGuard}                try_files $uri =404;
            }
    '';
  in
    redirects
    + staticAssetLocation
    + notFoundLocation
    + (
      if site.singlePageApp
      then ''
              location / {
        ${rateLimitDirectives}
        ${fallbackGuard}
        try_files $uri $uri/ /${site.index};
              }
      ''
      else ''
              location / {
        ${rateLimitDirectives}${documentError}                try_files $uri $uri/ =404;
              }
      ''
    );

  staticSiteMountPath = name: site:
    if site.mountPath != null
    then site.mountPath
    else "/srv/${name}";

  staticRouteName = siteName: route: "${siteName}-${sanitizeName route.serverName}-${sanitizeName route.path}";

  staticRoutesFromSites = staticSites:
    lib.concatMapAttrs
    (siteName: site:
      lib.listToAttrs
      (map
        (route: let
          normalizedPath = normalizeRoutePath route.path;
          routeName = staticRouteName siteName route;
        in
          assert lib.hasPrefix "/" normalizedPath;
          assert normalizedPath != "/"; {
            name = routeName;
            value = {
              service = null;
              mode = "static";
              serverName = route.serverName;
              path = normalizedPath;
              siteMountPath = staticSiteMountPath siteName site;
              siteIndex = site.index;
              siteSinglePageApp = site.singlePageApp;
              reservedPaths = site.reservedPaths or [];
              authRequest =
                if (site.authRequest or null) == null
                then route.authRequest or null
                else
                  assert (route.authRequest or null) == null || canonicalAuth route.authRequest == canonicalAuth site.authRequest;
                    site.authRequest;
              cacheControl = site.cacheControl or null;
              rateLimit = null;
            };
          })
        site.routes))
    staticSites;

  resolveRateLimit = rateLimit:
    ingressPolicy.resolveRateLimit {
      defaultRateLimit = rateLimitProfiles.default;
      rateLimit = rateLimit;
    };

  routeTryFilesTarget = route:
    if route.siteSinglePageApp
    then "${route.path}/${route.siteIndex}"
    else "=404";

  mkStaticRouteLocation = name: route: logging: let
    basePath = normalizeRoutePath route.path;
    rateLimitEnabled = route.rateLimit != null && route.rateLimit.enable;
    rateLimitDirectives =
      logging.staticDirectives
      + requestTelemetryRoute route
      + staticPolicyDirectives route
      + lib.optionalString rateLimitEnabled (locationRateLimitDirectives name route.rateLimit);
    prefixPath = "${basePath}/";
  in ''
        location = ${basePath} {
            return 307 ${prefixPath}$is_args$args;
        }

        location ^~ ${prefixPath} {
    ${rateLimitDirectives}        alias ${route.siteMountPath}/;
            index ${route.siteIndex};
            ${routeHtmlRewriteDirectives route null}
            try_files $uri $uri/ ${routeTryFilesTarget route};
            ${lib.optionalString (route.siteSinglePageApp && hasStaticPathPolicy route) ''
      location ~ \.[^/]+$ {
          ${rateLimitDirectives}
          try_files $uri =404;
      }
    ''}
        }
  '';

  routesForServer = serverName: routes:
    lib.filterAttrs (_: route: route.serverName == serverName) routes;

  defaultServerBlock = ''
    location / {
        return 404;
    }
  '';

  proxyRootsByServerName = proxyVhosts:
    lib.concatMapAttrs
    (proxyName: proxy:
      lib.listToAttrs
      (map
        (serverName: {
          name = serverName;
          value = proxy // {name = proxyName;};
        })
        proxy.serverNames))
    proxyVhosts;

  staticRootsByServerName = staticSites:
    lib.concatMapAttrs
    (siteName: site:
      lib.listToAttrs
      (map
        (serverName: {
          name = serverName;
          value = site // {name = siteName;};
        })
        site.serverNames))
    staticSites;

  redirectRootsByServerName = redirectVhosts:
    lib.concatMapAttrs
    (redirectName: redirect:
      lib.listToAttrs
      (map
        (serverName: {
          name = serverName;
          value = redirect // {name = redirectName;};
        })
        redirect.serverNames))
    redirectVhosts;

  rootHostnameConflicts = {
    staticSites ? {},
    proxyVhosts ? {},
    redirectVhosts ? {},
  }: let
    claims = kind: roots:
      lib.concatLists (lib.mapAttrsToList (name: root:
        map (host: {
          inherit host;
          owner = "${kind} ${name}";
        }) (builtins.filter builtins.isString root.serverNames))
      roots);
    byHost =
      lib.groupBy (claim: claim.host)
      (claims "site" staticSites ++ claims "proxy" proxyVhosts ++ claims "redirect" redirectVhosts);
  in
    lib.mapAttrsToList (host: owners: "Nginx hostname ${host} has multiple root owners: ${lib.concatMapStringsSep ", " (claim: claim.owner) owners}.")
    (lib.filterAttrs (_: owners: builtins.length owners > 1) byHost);

  mkMergedServer = {
    serverName,
    rootRedirectVhost ? null,
    rootStaticSite ? null,
    rootProxy ? null,
    routes ? {},
    staticRateLimit,
    listenDirectives,
    serverExtraDirectives,
    requestTelemetry,
  }: let
    canonical = httpsOrigin (
      if rootStaticSite == null
      then null
      else rootStaticSite.canonicalOrigin or null
    );
    alias = canonical != null && serverName != canonical.host;
    logging = telemetry.server {
      accessLog = rootProxy == null || (rootProxy.accessLog or true);
      analyticsLog =
        if rootStaticSite == null
        then null
        else rootStaticSite.analyticsLog or null;
      analyticsLanguage = rootStaticSite != null && (rootStaticSite.analyticsLanguage or false);
      browserPagePattern =
        if browserTelemetryEnabled rootStaticSite
        then browserPagePattern rootStaticSite.browserPageviews
        else null;
      mode =
        if !requestTelemetry
        then "off"
        else if rootStaticSite != null && rootStaticSite ? telemetryHosts
        then
          if builtins.elem serverName rootStaticSite.telemetryHosts
          then rootStaticSite.telemetryMode
          else "off"
        else rootStaticSite.telemetryMode or "logs-and-metrics";
      inherit reservedPattern;
      exactHost = rootStaticSite != null && httpsOrigin ("https://" + serverName) != null;
      # Static aliases share the canonical site label; a proxy has only
      # its own configured vhost and mount identities.
      site =
        if rootStaticSite == null
        then null
        else rootStaticSite.telemetrySite or (builtins.head rootStaticSite.serverNames);
    };
    rootAuth =
      if rootStaticSite == null
      then null
      else rootStaticSite.authRequest or null;
    protectedRoutes = lib.mapAttrs (_: route:
      if rootAuth == null
      then route
      else
        assert (route.authRequest or null) == null || canonicalAuth route.authRequest == canonicalAuth rootAuth;
          route
          // {
            authRequest = rootAuth;
          })
    routes;
    authRequests =
      lib.unique
      (lib.filter
        (auth: auth != null)
        ([rootAuth]
          ++ (lib.optional (rootProxy != null) (rootProxy.authRequest or null))
          ++ map (route: route.authRequest or null) (builtins.attrValues protectedRoutes)));
    authChecks = uniqueAuthBy authCheckPath (map canonicalAuth authRequests);
    authProviders =
      uniqueAuthBy
      (auth:
        if auth.provider == "uauth"
        then "uauth"
        else "oauth2-proxy:${auth.prefix}")
      (map (auth: builtins.removeAttrs auth ["allowedGroups" "policy"]) authChecks);
    reservedPattern =
      "^("
      + lib.concatStringsSep "|" (map routeRegexEscape (lib.unique (
        staticReservedPaths
        ++ (
          if rootStaticSite == null
          then []
          else rootStaticSite.reservedPaths or []
        )
        ++ lib.concatMap authNamespacePaths authProviders
      )))
      + ")(/|$)";
    authLocationBlocks =
      lib.concatStringsSep "\n"
      (map
        (auth:
          if (auth.provider or "oauth2-proxy") == "oauth2-proxy"
          then mkOauth2ProxyAuthLocations serverName auth
          else if auth.provider == "uauth"
          then uauth.locations auth
          else throw "Unsupported auth_request provider: ${auth.provider}")
        authProviders)
      + lib.concatMapStringsSep "\n" (auth:
        if (auth.provider or "oauth2-proxy") == "uauth"
        then uauth.checkLocation auth (authCheckPath auth)
        else mkGroupAuthLocation serverName auth)
      authChecks;
    uauthBoundary = builtins.any (auth: auth.provider == "uauth") authProviders;
    routeBlocks =
      lib.concatStringsSep "\n"
      (lib.mapAttrsToList
        (name: route:
          if route.mode == "static"
          then mkStaticRouteLocation name (route // {requestTelemetry = logging.enabled;}) logging
          else
            mkProxyRouteLocation name (route
              // {
                inherit uauthBoundary;
                requestTelemetry = logging.enabled;
              }))
        protectedRoutes);
    rootBlock =
      if rootRedirectVhost != null
      then ''
        location / {
            return ${toString (rootRedirectVhost.status or 307)} ${rootRedirectVhost.target}${lib.optionalString (rootRedirectVhost.preserveQuery or true) "$is_args$args"};
        }
      ''
      else if rootStaticSite != null
      then let
        mountPath = staticSiteMountPath rootStaticSite.name rootStaticSite;
      in ''
        root ${mountPath};
        index ${rootStaticSite.index};

        ${staticSiteLocation rootStaticSite.name rootStaticSite staticRateLimit logging reservedPattern}
      ''
      else if rootProxy != null
      then
        mkProxyRootLocation rootProxy.name (rootProxy
          // {
            inherit uauthBoundary;
            requestTelemetry = logging.enabled;
          })
      else defaultServerBlock;
  in
    if alias
    then ''
      server {
        ${lib.concatStringsSep "\n" listenDirectives}
        server_name ${serverName};
        ${serverExtraDirectives}
        access_log off;
        include /etc/nginx/conf.d/lib/http-security.conf;
        if ($request_method !~ "^(GET|HEAD)$") { return 421; }
        return 308 ${canonical.origin}$request_uri;
      }
    ''
    else
      assert rootRedirectVhost != null || rootStaticSite != null || rootProxy != null || routes != {};
      assert lib.assertMsg (!browserTelemetryEnabled rootStaticSite || rootAuth == null)
      "Browser telemetry currently requires a public static site.";
      assert lib.assertMsg (logging.directives == "" || !(lib.hasInfix "access_log" serverExtraDirectives))
      "nginx: selected access logs are owned by the renderer; do not override them with serverExtraDirectives."; ''
              server {
        ${lib.concatMapStringsSep "\n" (directive: "        ${directive}") listenDirectives}
                server_name ${serverName};
        ${lib.optionalString (!(rootStaticSite.absoluteRedirect or true)) "        absolute_redirect off;"}
        ${serverExtraDirectives}${lib.optionalString (logging.directives != "") "\n        ${logging.directives}"}

                include /etc/nginx/conf.d/lib/http-security.conf;

        ${authLocationBlocks}
        ${lib.optionalString (routeBlocks != "") routeBlocks}
        ${lib.optionalString (browserTelemetryEnabled rootStaticSite) (browserTelemetryLocation rootStaticSite logging)}
        ${rootBlock}
              }
      '';
in rec {
  inherit mkTimeout mkTimeouts rateLimitProfiles rootHostnameConflicts;
  ingressComposerFor = serviceRegistry:
    ingressComposerLib.mkIngressComposer {
      inherit lib rateLimitProfiles serviceRegistry;
    };
  authRequestType = authRequestTypeDef;
  inherit authTransportOptions authPolicyOptions authNamespacePaths staticReservedPaths;
  proxyVhostType = proxyVhostTypeDef;
  redirectVhostType = redirectVhostTypeDef;
  routeType = routeTypeDef;
  backendOptions =
    lib.getAttrs [
      "upstreams"
      "resolver"
      "upstreamProtocol"
      "upstreamHost"
      "upstreamTlsName"
      "upstreamCaCertificate"
      "proxyBufferSize"
      "proxyBuffering"
      "proxyReadTimeout"
      "proxySendTimeout"
      "proxyRequestBuffering"
      "clientMaxBodySize"
      "useUpstreamCsp"
      "useUpstreamReferrer"
      "useUpstreamPermissionsPolicy"
    ]
    routeOptions;
  routeRateLimitOption = routeOptions.rateLimit;

  podman = {
    policy = import ./podman-policy.nix {inherit lib;};
    projection = {factProjection}:
      import ./podman-projection.nix {
        inherit factProjection;
        nginx = {
          inherit proxyVhostsFromInstances routesFromInstances;
        };
      };
  };

  model = {
    empty = {
      http = {
        proxies = {};
        redirects = {};
        routes = {};
        staticSites = {};
      };
      stream.proxies = {};
    };

    normalize = ingress: let
      http = ingress.http or {};
      stream = ingress.stream or {};
      normalizeRateLimited = _: value: {rateLimit = null;} // value;
      normalizeStream = _: value:
        {
          protocol = "tcp";
          proxyConnectTimeout = null;
          proxyTimeout = null;
          serverNames = [];
        }
        // value;
    in {
      http = {
        proxies = builtins.mapAttrs normalizeRateLimited (http.proxies or {});
        redirects = http.redirects or {};
        routes = builtins.mapAttrs normalizeRateLimited (http.routes or {});
        staticSites = http.staticSites or {};
      };
      stream.proxies = builtins.mapAttrs normalizeStream (stream.proxies or {});
    };

    types = {
      httpProxy = proxyVhostTypeDef;
      httpRedirect = redirectVhostTypeDef;
      httpRoute = routeTypeDef;
      streamProxy = streamProxyTypeDef;
      rateLimitProfile = ingressPolicy.rateLimitProfileType;
      rateLimitOverride = ingressPolicy.rateLimitOverrideType;
    };

    rateLimit = {
      default = ingressPolicy.defaultRateLimitProfile;
      profiles = rateLimitProfiles;
      resolve = ingressPolicy.resolveRateLimit;
    };
  };

  renderer = {
    http = args @ {ingress, ...}: let
      normalized = model.normalize ingress;
    in
      renderServers (
        builtins.removeAttrs args ["ingress"]
        // {
          proxyVhosts = normalized.http.proxies;
          redirectVhosts = normalized.http.redirects;
          nginxRoutes = normalized.http.routes;
          staticSites = normalized.http.staticSites;
        }
      );

    tls = args @ {ingress, ...}: let
      normalized = model.normalize ingress;
    in
      renderTlsServers (
        builtins.removeAttrs args ["ingress"]
        // {
          proxyVhosts = normalized.http.proxies;
          redirectVhosts = normalized.http.redirects;
          nginxRoutes = normalized.http.routes;
          staticSites = normalized.http.staticSites;
        }
      );

    stream = ingress:
      renderStreamProxies (model.normalize ingress).stream.proxies;
  };

  composeSource = ./compose/compose.yaml;

  baseFiles = {
    "nginx.conf".source = ./compose/nginx.conf;
    "conf.d".source = ./compose/conf.d;
    "conf.d/metrics-status.conf".text = ''
      server {
          listen 80 default_server;
          server_name _;

          location = /nginx_status {
              stub_status;
              access_log off;
              allow 127.0.0.1;
              allow ::1;
              allow 10.0.0.0/8;
              allow 172.16.0.0/12;
              allow 192.168.0.0/16;
              deny all;
          }

          location / {
              return 404;
          }
      }
    '';
  };

  proxyVhostsFromInstances = {defaultHost ? "localhost"}: instances:
    lib.concatMapAttrs
    (serviceName: service:
      lib.concatMapAttrs
      (
        portName: portCfg:
          mkProxyVhost {
            defaultHost = defaultHost;
          }
          serviceName
          portName
          portCfg
      )
      service.exposedPorts)
    instances;

  routesFromInstances = {defaultHost ? "localhost"}: instances:
    lib.concatMapAttrs
    (serviceName: service:
      lib.concatMapAttrs
      (
        portName: portCfg:
          mkDynamicRoutes {
            defaultHost = defaultHost;
          }
          serviceName
          portName
          portCfg
      )
      service.exposedPorts)
    instances;

  dependencyServices = proxyVhosts:
    lib.unique (lib.filter (s: s != null) (map (proxy: proxy.service) (builtins.attrValues proxyVhosts)));

  renderProxyServers = proxyVhosts:
    renderServers {
      inherit proxyVhosts;
    };

  requestTelemetryLogName = telemetry.logName;
  requestTelemetryModes = telemetry.modes;

  mkStaticSite = {
    serverNames ? [],
    rootPath,
    mountPath ? null,
    index ? "index.html",
    singlePageApp ? false,
    notFoundPage ? null,
    routes ? [],
    authRequest ? null,
    redirects ? [],
    cacheControl ? null,
    analyticsLog ? null,
    analyticsLanguage ? false,
    browserPageviews ? [],
    browserTelemetryOrigin ? null,
    telemetrySite ? null,
    telemetryMode ? null,
    canonicalOrigin ? null,
    absoluteRedirect ? true,
    reservedPaths ? [],
  }:
    assert canonicalOrigin == null || (let parsed = httpsOrigin canonicalOrigin; in parsed != null && builtins.elem parsed.host serverNames);
    assert builtins.all (path: builtins.match "/[A-Za-z0-9_/-]+" path != null) reservedPaths;
    assert lib.assertMsg (notFoundPage == null || (!singlePageApp && builtins.match "[A-Za-z0-9_-][A-Za-z0-9._-]*[.]html" notFoundPage != null))
    "Static site notFoundPage requires a document site and an HTML filename in its root.";
    assert telemetryMode == null || builtins.elem telemetryMode telemetry.modes;
    assert telemetrySite == null || telemetry.safeSite telemetrySite;
    assert analyticsLog == null || builtins.match "/[a-zA-Z0-9_./-]+" analyticsLog != null;
    assert lib.allUnique browserPageviews
    && lib.all (
      path:
        builtins.stringLength path
        <= 160
        && builtins.match "/([A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*)?" path != null
        && !(lib.any (prefix: path == prefix || lib.hasPrefix "${prefix}/" path) staticReservedPaths)
    )
    browserPageviews;
    assert browserPageviews
    == []
    || (let
      parsed = httpsOrigin browserTelemetryOrigin;
    in
      parsed != null && builtins.elem parsed.host serverNames);
    assert cacheControl == null || builtins.match "[a-zA-Z0-9_,= -]+" cacheControl != null;
      {
        inherit serverNames rootPath mountPath index singlePageApp routes;
      }
      // lib.optionalAttrs (authRequest != null) {authRequest = authRequest;}
      // lib.optionalAttrs (redirects != []) {redirects = redirects;}
      // lib.optionalAttrs (notFoundPage != null) {notFoundPage = notFoundPage;}
      // lib.optionalAttrs (cacheControl != null) {cacheControl = cacheControl;}
      // lib.optionalAttrs (analyticsLog != null) {analyticsLog = analyticsLog;}
      // lib.optionalAttrs analyticsLanguage {analyticsLanguage = true;}
      // lib.optionalAttrs (browserPageviews != []) {inherit browserPageviews browserTelemetryOrigin;}
      // lib.optionalAttrs (telemetryMode != null) {telemetryMode = telemetryMode;}
      // lib.optionalAttrs (telemetrySite != null) {telemetrySite = telemetrySite;}
      // lib.optionalAttrs (!absoluteRedirect) {inherit absoluteRedirect;}
      // lib.optionalAttrs (canonicalOrigin != null) {canonicalOrigin = canonicalOrigin;}
      // lib.optionalAttrs (reservedPaths != []) {reservedPaths = reservedPaths;};

  renderStaticServers = {
    rateLimit ? null,
    nginxRoutes ? {},
    requestTelemetry ? false,
    telemetryExcludeHosts ? [],
  }: staticSites:
    renderServers {
      inherit rateLimit nginxRoutes staticSites requestTelemetry telemetryExcludeHosts;
      proxyVhosts = {};
    };

  renderServers = {
    rateLimit ? null,
    nginxRoutes ? {},
    proxyVhosts ? {},
    redirectVhosts ? {},
    staticSites ? {},
    includeHttpPreamble ? true,
    includeSharedHttpPreamble ? true,
    listenDirectives ? ["listen 80;"],
    serverExtraDirectives ? "",
    requestTelemetry ? false,
    telemetryExcludeHosts ? [],
  }: let
    resolvedRateLimit = resolveRateLimit rateLimit;
    namedStaticSites =
      lib.mapAttrs
      (name: site: site // {name = name;})
      staticSites;
    rootRedirectVhostsByServerName = redirectRootsByServerName redirectVhosts;
    staticRoutes =
      lib.mapAttrs
      (_: route: route // {rateLimit = resolvedRateLimit;})
      (staticRoutesFromSites namedStaticSites);
    staticVhosts =
      lib.mapAttrs
      (_: _: {
        rateLimit = resolvedRateLimit;
      })
      (lib.filterAttrs (_: site: site.serverNames != []) namedStaticSites);
    rootProxyVhostsByServerName = proxyRootsByServerName proxyVhosts;
    rootStaticSitesByServerName = staticRootsByServerName namedStaticSites;
    hostnameConflicts = rootHostnameConflicts {
      inherit redirectVhosts proxyVhosts;
      staticSites = namedStaticSites;
    };
    rateLimitZones =
      renderRateLimitZones (staticVhosts // staticRoutes // nginxRoutes // proxyVhosts)
      + lib.optionalString (lib.any browserTelemetryEnabled (builtins.attrValues namedStaticSites))
      (mkRateLimitZone browserTelemetryZoneName browserTelemetryRateLimit);
    rateLimitPreamble =
      lib.optionalString
      (includeSharedHttpPreamble && rateLimitZones != "")
      "${mkClientAddrPrefixKeyMap}\n";
    proxyUpstreamBlocks =
      lib.concatStringsSep "\n"
      (lib.mapAttrsToList (name: proxy: mkUpstreamBlock name proxy.upstreams) proxyVhosts);
    routeUpstreamBlocks =
      lib.concatStringsSep "\n"
      (lib.mapAttrsToList
        (name: route:
          if route.mode == "upstream" && (route.resolver or null) == null
          then mkUpstreamBlock name route.upstreams
          else "")
        nginxRoutes);
    serverNames = lib.unique (
      builtins.attrNames rootRedirectVhostsByServerName
      ++ builtins.attrNames rootStaticSitesByServerName
      ++ builtins.attrNames rootProxyVhostsByServerName
      ++ map (route: route.serverName) (builtins.attrValues (staticRoutes // nginxRoutes))
    );
    servers =
      lib.concatStringsSep "\n"
      (map
        (serverName:
          assert !(builtins.hasAttr serverName rootRedirectVhostsByServerName && builtins.hasAttr serverName rootStaticSitesByServerName);
          assert !(builtins.hasAttr serverName rootRedirectVhostsByServerName && builtins.hasAttr serverName rootProxyVhostsByServerName);
          assert !(builtins.hasAttr serverName rootStaticSitesByServerName && builtins.hasAttr serverName rootProxyVhostsByServerName);
            mkMergedServer {
              inherit serverName;
              rootRedirectVhost = rootRedirectVhostsByServerName.${serverName} or null;
              rootStaticSite = rootStaticSitesByServerName.${serverName} or null;
              rootProxy = rootProxyVhostsByServerName.${serverName} or null;
              routes = routesForServer serverName (staticRoutes // nginxRoutes);
              staticRateLimit = resolvedRateLimit;
              inherit listenDirectives serverExtraDirectives;
              requestTelemetry = requestTelemetry && !(builtins.elem serverName telemetryExcludeHosts);
            })
        serverNames);
  in
    if hostnameConflicts != []
    then throw (lib.concatStringsSep "\n" hostnameConflicts)
    else if includeHttpPreamble
    then
      lib.optionalString
      (rateLimitZones != "")
      "${rateLimitPreamble}${rateLimitZones}\n${proxyUpstreamBlocks}\n${routeUpstreamBlocks}\n${servers}"
      + lib.optionalString
      (rateLimitZones == "")
      "${proxyUpstreamBlocks}\n${routeUpstreamBlocks}\n${servers}"
    else servers;

  # HTTP-scope singleton required by every rate-limit zone that uses the
  # normalized client-prefix key. Composable route fragments suppress their
  # inline copy and include this once in the enclosing configuration.
  renderHttpSharedPreamble = mkClientAddrPrefixKeyMap;

  staticSiteComposeOverride = staticSites:
    lib.generators.toYAML {} {
      services.nginx.volumes =
        map
        (name: let
          site = staticSites.${name};
        in "${toString site.rootPath}:${staticSiteMountPath name site}:ro")
        (builtins.attrNames staticSites);
    };

  nginxExporterPort = 9113;

  nginxExporterConfig = {
    httpPort,
    enable ? true,
    port ? nginxExporterPort,
  }: {
    inherit enable port;
    listenAddress = "127.0.0.1";
    scrapeUri = "http://127.0.0.1:${toString httpPort}/nginx_status";
  };

  ########################################
  # High-level compose helpers
  ########################################

  # Split vhosts/routes/redirects/staticSites into two groups based on a set
  # of server names. Returns { matched = {...}; rest = {...}; } for each.
  splitByServerNames = hostnameSet: {
    proxyVhosts,
    nginxRoutes ? {},
    redirectVhosts ? {},
    staticSites ? {},
  }: let
    hasAny = names: builtins.any (n: builtins.elem n hostnameSet) names;
    isVhost = _: v: hasAny (v.serverNames or []);
    isRoute = _: r: builtins.elem (r.serverName or "") hostnameSet;
    isRedirect = _: r: hasAny (r.serverNames or []);
    isStatic = _: s: hasAny (s.serverNames or []);
  in {
    matched = {
      proxyVhosts = lib.filterAttrs isVhost proxyVhosts;
      nginxRoutes = lib.filterAttrs isRoute nginxRoutes;
      redirectVhosts = lib.filterAttrs isRedirect redirectVhosts;
      staticSites = lib.filterAttrs isStatic staticSites;
    };
    rest = {
      proxyVhosts = lib.filterAttrs (n: v: !(isVhost n v)) proxyVhosts;
      nginxRoutes = lib.filterAttrs (n: r: !(isRoute n r)) nginxRoutes;
      redirectVhosts = lib.filterAttrs (n: r: !(isRedirect n r)) redirectVhosts;
      staticSites = lib.filterAttrs (n: s: !(isStatic n s)) staticSites;
    };
  };

  # Render a TLS server config (listen 443 ssl + cert directives).
  # Shorthand for renderServers with TLS listen directives and cert paths.
  renderTlsPreamble = {
    certPath,
    keyPath,
    deferCertificateLoad ? false,
    certPathVariable ? "nginx_tls_certificate",
    keyPathVariable ? "nginx_tls_certificate_key",
    listenPort ? 443,
    rejectUnknownServerNames ? false,
  }: let
    certVariableRef = "$" + certPathVariable;
    keyVariableRef = "$" + keyPathVariable;
    deferredCertificateMaps = lib.optionalString deferCertificateLoad ''
      map $ssl_server_name ${certVariableRef} {
          default ${certPath};
      }

      map $ssl_server_name ${keyVariableRef} {
          default ${keyPath};
      }

    '';
    unknownServerNameRejector = lib.optionalString rejectUnknownServerNames ''
      server {
          listen ${toString listenPort} ssl default_server;
          ssl_reject_handshake on;
      }

    '';
  in
    deferredCertificateMaps + unknownServerNameRejector;

  renderTlsServers = {
    rateLimit ? null,
    nginxRoutes ? {},
    proxyVhosts ? {},
    redirectVhosts ? {},
    staticSites ? {},
    certPath,
    keyPath,
    deferCertificateLoad ? false,
    certPathVariable ? "nginx_tls_certificate",
    keyPathVariable ? "nginx_tls_certificate_key",
    listenPort ? 443,
    rejectUnknownServerNames ? false,
    includeTlsPreamble ? true,
    requestTelemetry ? false,
    telemetryExcludeHosts ? [],
  }: let
    tlsDirectives = [
      "listen ${toString listenPort} ssl;"
      "http2 on;"
    ];
    certVariableRef = "$" + certPathVariable;
    keyVariableRef = "$" + keyPathVariable;
    effectiveCertPath =
      if deferCertificateLoad
      then certVariableRef
      else certPath;
    effectiveKeyPath =
      if deferCertificateLoad
      then keyVariableRef
      else keyPath;
    tlsPreamble = renderTlsPreamble {
      inherit
        certPath
        certPathVariable
        deferCertificateLoad
        keyPath
        keyPathVariable
        listenPort
        rejectUnknownServerNames
        ;
    };
  in
    lib.optionalString includeTlsPreamble tlsPreamble
    + renderServers {
      inherit rateLimit nginxRoutes proxyVhosts redirectVhosts staticSites requestTelemetry telemetryExcludeHosts;
      includeHttpPreamble = false;
      listenDirectives = tlsDirectives;
      serverExtraDirectives = ''
        ssl_certificate ${effectiveCertPath};
        ssl_certificate_key ${effectiveKeyPath};
      '';
    };

  phaseRoutes = import ./phase-routes.nix;

  # Generate https.override.yml content for the nginx compose instance.
  httpsOverrideYaml = {
    internalTlsProxyPort,
    internalTlsContainerPort ? 443,
    portMappings ? ["${toString internalTlsProxyPort}:${toString internalTlsContainerPort}"],
    streamPortMappings ? [],
    extraHosts ? ["host.containers.internal:host-gateway"],
    volumes ? [],
  }: let
    toYaml = lib.generators.toYAML {};
  in
    toYaml {
      services.nginx =
        {
          ports = portMappings ++ streamPortMappings;
          extra_hosts = extraHosts;
        }
        // lib.optionalAttrs (volumes != []) {
          inherit volumes;
        };
    };

  # Generate network.override.yml content for the nginx compose instance.
  networkOverrideYaml = subnet:
    (lib.generators.toYAML {}) {
      networks.default.ipam.config = [{inherit subnet;}];
    };

  inherit
    mkPathRouteName
    renderStreamProxiesFromExposedPorts
    renderStreamProxies
    sanitizeRouteNamePart
    streamPortMappingsFromExposedPorts
    streamPortMappings
    streamProxiesFromExposedPorts
    streamProxyDnatInputRulesFromExposedPorts
    streamProxyDnatInputRules
    streamProxyPortsForProtocol
    streamProxyTypeDef
    ;
}
