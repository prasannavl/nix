# Websites

`ab.services.websites` owns website declarations. It selects enabled product
instances, matches published API paths to their sites and resolves access
policies into declarations for the nginx renderer.

## Use the module on a host

Import `ab.services.websites.module` with the option path your host uses. This
example declares one static website and its host-side log directory.

```nix
{ab, pkgs, ...}: {
  imports = [
    (ab.services.websites.module {optionPath = ["services" "websites"];})
  ];

  services.websites = {
    enable = true;
    logDirectory = "/var/log/docs";
    sites.docs = {
      origin = "https://docs.example.test";
      root = pkgs.writeTextDir "index.html" "<h1>Documentation</h1>";
    };
  };
}
```

The module publishes `projection.staticSites` and `projection.nginxRoutes` for
custom renderers. On a Podman origin, `ab.services.nginx.websitesModule` imports
this module, feeds both projections to nginx, mounts site roots and credential
directories read-only, and provisions managed logs. See the
[Podman origin example](../../../docs/nginx.md#serve-packaged-websites-on-a-podman-origin).

Analytics consumers can read `pageSources`, `pageLogFiles` and
`signalInventory`. A host can supply `httpServices`, native `uauthInstances`, a
`requests` policy and `excludeHosts`. For containerized nginx, `rendererLogPath`
maps a host log file to the path visible to the renderer and `serviceMountError`
validates that mounted upstreams are reachable from the container.

`websites.requestBindings` connects an optional Vector collector to that same
policy. A static instance can select `observability.requests`, and a site can
attach `bindings.vector.requests.mode`. Both contribute to the collector's
per-site overrides. The binder can include additional hostnames served by the
origin when deciding whether the collector should run.

## Reuse the declarations

With `websites = ab.services.websites`, choose the entry point your module
needs.

| Task                                                               | Entry point                                                                |
| ------------------------------------------------------------------ | -------------------------------------------------------------------------- |
| Install named instance declarations and their systemd/route wiring | `websites.instances.module { servicesPath = ["services" "example"]; }`     |
| Declare disabled package defaults for an instance                  | `websites.instances.mk`                                                    |
| Serve a packaged website under a hostname group                    | `websites.instances.serve`                                                 |
| Select enabled instances and match their published paths to a site | `websites.instances.select`, `websites.instances.resolve`                  |
| Extend the typed site, route or backend records                    | `websites.siteOptions`, `websites.routeOptions`, `websites.backendOptions` |
| Declare named backends, identity providers and access policies     | `websites.options`                                                         |
| Resolve site records directly                                      | `websites.resolve { settings = settings; }`                                |

`websites.instances.mk { static = package; inherit origin; }` supplies
overridable settings for a named instance. It sets `enable = false` by default,
so the host can import the package's declaration and enable it independently.

`websites.instances.serve ["example.test" "www.example.test"]` enables the site
and uses the first hostname for its HTTPS origin. The selected origin takes
precedence over a package's `mkDefault`. An explicit instance origin wins, and a
preview outside the group inherits no aliases. Use `serve null` when a stack
omits the group and the site should keep its package origin.

Use `api = package;` for an HTTP server. The package supplies its executable
through `meta.mainProgram`. For example, a Rust package can supply a binary and
a JavaScript package can supply an executable launcher for its chosen runtime.
Both receive `HOST`, `PORT`, `SITE_ORIGIN` and, when configured,
`DATABASE_URL_FILE`. A package declares `websiteDatabase = "urlFile"` to require
that database credential. A package with `websiteDatabase = "sqliteFile"`
receives `SQLITE_PATH=/var/lib/<unit>/database.sqlite`. Systemd creates the
unit's private state directory (mode 0700). Initialize or upgrade the file
before starting its API. The instance can run privately with no published paths.

`websites.instances.module` declares `websites.instances.<name>` under the
selected service namespace, configures each enabled package and installs the
shared connection schema. A private API can run with this module alone. Static
sites and published API paths also need `websites.module` at the same website
option path. A deployment can supply listener defaults and a unit naming
convention. Subscribers contribute event preloads. A package using the
`node-diagnostics` transport can declare `runtime = "bun";` in its
`websiteEvents` capability. The unit then loads subscribers through
`BUN_OPTIONS`. Existing Node producers use `NODE_OPTIONS` by default. Local
services can reserve listeners. For custom composition,
`websites.instances.resolve { selection, enabledSites, … }` returns `sites`,
`routesFor`, `services`, `connections` and `assertions`.

`websites.resolve` returns `assertions` and a `projection` containing hostname
claims, static sites, backend routes and credential directories. Consumers can
read `projection.hosts` when they only need to know who serves each hostname. It
accepts `pageLogs`, `httpServices`, `serviceMountError` and `uauthInstances`
when the host supplies those inputs. The
[standalone composition test](../../tests/website-composition.nix) configures
product instances and uses their results with the website module.

## Routing and access

Declared mounts must not conflict with redirects or reserved auth namespaces.
Application lifecycle, concrete packages, network topology and volume ownership
are not part of this model. Whole-site authorization cannot be weakened by a
mount. No protected asset, SPA fallback or download is public.

Origin-bound mounted HTTP endpoints and uauth policy selection require canonical
origin handling. A route selects exactly one named backend or service and named
endpoint. The HTTP service owns its process and publishes its endpoints using
the `backendOptions` schema. Declare the canonical HTTPS `origin`, optional
additional `aliases`, and package `root`. Reordering aliases cannot change the
canonical host. Aliases redirect only GET/HEAD to the canonical origin; other
methods receive 421 rather than forwarding credentials or mutation bodies.
Public static-only aliases can still serve the same content. Identity namespaces
must have one owner; multiple policies over that owner remain supported. Unknown
API/auth paths cannot fall through to an SPA. Website mounts preserve the full
application path, redirects, HTML links and cookie paths; only translated
ingress routes use prefix adaptation. The auth renderer strips reserved uauth
session/flow cookies on application mounts, but same-origin applications still
share the website's trusted browser origin. HTTPS backends require a CA path in
the nginx namespace and a verification hostname (explicit TLS name or upstream
host). Protected upstream cache headers are replaced, not appended.

Website projections request relative directory redirects from nginx and reserve
API and authentication namespaces for their owners. OAuth2 website policies
supply the public origin to the renderer. This preserves the original request
through sign-in and applies private cache policy to protected content. Generic
ingress declarations without a public origin keep the configured upstream cache
policy and the existing browser redirect to the OAuth2 sign-in endpoint.

Each enabled site owns its canonical hostname and aliases on the listener.
Document sites can set `notFoundPage = "404.html"` to serve that file with
status 404 for missing page URLs. Asset and reserved API/auth paths keep their
ordinary error responses. Protected sites apply their usual access policy.

Pageview logging belongs to static locations. Server-level log selection
preserves operational telemetry without re-enabling inherited raw access logs.
The renderer shares effective auth namespace definitions with website
resolution, caches the normalized request URI before internal redirects, and
never counts upstream HTML as a static pageview.

The binder may supply resolved native uauth facts. A named identity with
`uauthInstance = "customers"` derives its adapter, listener, public origin and
credential scope from that instance; do not also set those transport fields.
Explicit external providers remain supported. OAuth2 Proxy defaults retain their
existing endpoint. uauth is verdict-only; reject its irrelevant header
forwarding, resolver and callback-prefix overrides. Literal endpoint syntax and
port bounds are checked for both identity and backend mounts. The optional
`serviceMountError` accepts a selected service endpoint and returns null or a
diagnostic. For example, a containerized host can use
`ab.services.support.isLoopbackUpstream` to check that nginx can reach an
advertised upstream. The check applies when a site mounts the service endpoint.

The resolver evaluates named identities/backends once and resolves each site's
selected policy facts once. Public access is a resolved record with no auth; an
invalid policy is not public. Claims, credential mounts, origin behavior, route
validation and emitted auth declarations consume those same facts. Subtree
overlap checking visits mount ancestors rather than all other mounts.
