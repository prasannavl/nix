{
  lib,
  nginx,
}: let
  backendOptions =
    nginx.backendOptions
    // {
      origin = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Exact HTTPS origin required by an origin-bound HTTP application.";
      };
    };
  identityType = lib.types.submodule ({config, ...}: {
    options =
      lib.getAttrs ["prefix" "resolver" "publicOrigin" "clientMaxBodySize"] nginx.authTransportOptions
      // {
        # Only accept old redundant settings when they match the derived values.
        externalScheme = nginx.authTransportOptions.externalScheme // {internal = true;};
        credentialIncludeFile = nginx.authTransportOptions.credentialIncludeFile // {internal = true;};
        adapter =
          nginx.authTransportOptions.provider
          // {
            default =
              if config.uauthInstance == null
              then "oauth2-proxy"
              else "uauth";
          };
        upstream =
          nginx.authTransportOptions.upstream
          // {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Plain host[:port]; omit for a native uauth instance reference or the default OAuth2 Proxy endpoint.";
          };
        passHeaders =
          nginx.authTransportOptions.passHeaders
          // {
            default = config.adapter == "oauth2-proxy";
          };
        uauthInstance = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Reference a native uauth instance; listener, origin and credential directory are resolved from that instance.";
        };
        credentialDirectory = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Scoped runtime uauth include directory, mounted read-only.";
        };
      };
  });
  policyType = lib.types.submodule {
    options = {
      groups = nginx.authPolicyOptions.allowedGroups;
      entitlement =
        nginx.authPolicyOptions.policy
        // {
          type = lib.types.nullOr nginx.authPolicyOptions.policy.type;
          default = null;
        };
      identity = lib.mkOption {
        type = lib.types.str;
        description = "Name of the registered identity instance.";
      };
    };
  };
  accessPolicy = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = "Effective whole-site access policy; null is explicitly public.";
  };
  routeOptions = {
    backend = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Named explicitly configured backend.";
    };
    service = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Service-owned HTTP connection reference; mutually exclusive with backend.";
    };
    endpoint = lib.mkOption {
      type = lib.types.str;
      default = "http";
      description = "Named HTTP endpoint of the selected service.";
    };
    match = lib.mkOption {
      type = lib.types.enum ["exact" "prefix"];
      default = "exact";
      description = "Exact path or path subtree (including the base path).";
    };
    access.policy =
      accessPolicy
      // {
        description = "Optional route policy; null inherits the whole-site policy.";
      };
    rateLimit = nginx.routeRateLimitOption;
  };
in {
  inherit backendOptions routeOptions;
  options = {
    providers.identity = lib.mkOption {
      type = lib.types.attrsOf identityType;
      default = {};
      description = "Named forward-auth provider instances; access policy is separate.";
    };
    policies = lib.mkOption {
      type = lib.types.attrsOf policyType;
      default = {};
      description = "Named authorization policies over one identity provider.";
    };
    providers.backends = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {options = backendOptions;});
      default = {};
      description = "Named HTTP backend instances; service lifecycle is independent.";
    };
  };
  siteOptions = {
    pageLog = lib.mkEnableOption "a sanitized page-request log without a subscriber";
    pageLogLanguage = lib.mkEnableOption "the browser's preferred base language in opted-in page-request logs";
    browserPageviews = lib.mkOption {
      type = lib.types.listOf (lib.types.strMatching "/([A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*)?");
      default = [];
      description = "Canonical public page paths owned by browser telemetry rather than document requests.";
    };
    access.policy = accessPolicy;
    routes = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {options = routeOptions;});
      default = {};
      description = "Named backend mounts by URL path; site access is inherited.";
    };
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Include this site in the hosting projection.";
    };
    origin = lib.mkOption {
      type = lib.types.str;
      description = "Canonical HTTPS origin (including a non-default port when needed).";
    };
    aliases = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Additional hostnames, never the canonical host.";
    };
    root = lib.mkOption {
      type = lib.types.package;
      description = "Immutable public document root.";
    };
    index = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_-][A-Za-z0-9._-]*";
      default = "index.html";
      description = "Index filename within the static root.";
    };
    singlePageApp = lib.mkEnableOption "SPA fallback for non-asset paths";
    notFoundPage = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[A-Za-z0-9_-][A-Za-z0-9._-]*[.]html");
      default = null;
      description = "Optional HTML filename in the static root for missing document paths.";
    };
    redirects = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          from = lib.mkOption {type = lib.types.str;};
          to = lib.mkOption {type = lib.types.str;};
          status = lib.mkOption {
            type = lib.types.enum [301 302 303 307 308];
            default = 308;
          };
        };
      });
      default = [];
      description = "Exact redirects preserving query strings.";
    };
  };
}
