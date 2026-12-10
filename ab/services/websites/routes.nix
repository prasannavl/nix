{
  lib,
  support,
  settings,
  access,
  httpServices,
  serviceMountError,
}: let
  backends = settings.providers.backends;
  effectivePolicy = site: route:
    if route.access.policy == null
    then site.access.policy
    else route.access.policy;
  validPath = path:
    builtins.match "/[A-Za-z0-9_./-]+" path
    != null
    && builtins.all (part: !builtins.elem part ["" "." ".."]) (lib.splitString "/" (lib.removePrefix "/" path));
  covers = path: prefix: other:
    path == other || (prefix && lib.hasPrefix "${path}/" other);
  overlaps = path: prefix: other: otherPrefix:
    covers path prefix other || covers other otherPrefix path;
  validBackend = backend:
    backend.upstreams
    != []
    && ((backend.origin or null) == null || support.httpsOriginHost backend.origin != null)
    && (backend.resolver == null || builtins.length backend.upstreams == 1)
    && builtins.all support.validUpstream backend.upstreams
    && (backend.upstreamHost == null || support.parseUpstreamHost backend.upstreamHost != null)
    && (backend.upstreamProtocol
      != "https"
      || (
        backend.upstreamCaCertificate
        != null
        && builtins.match "/[A-Za-z0-9_./-]+" backend.upstreamCaCertificate != null
        && backend.upstreamTlsName != null
        && (let
          tlsName =
            if backend.upstreamTlsName == "auto"
            then backend.upstreamHost
            else backend.upstreamTlsName;
        in
          tlsName != null && support.httpsOriginHost ("https://" + tlsName) == tlsName)
      ));
  backendChecks = lib.mapAttrs (_: validBackend) backends;
  serviceTargets = lib.mapAttrs (service:
    lib.mapAttrs (name: backend: let
      reason =
        if validBackend backend
        then serviceMountError backend
        else "has invalid upstream or TLS settings.";
    in
      if reason == null
      then {target = backend;}
      else {error = "${service}.${name} ${reason}";}))
  httpServices;
  targetFor = route:
    if route.service != null && route.backend == null
    then
      if !(builtins.hasAttr route.service serviceTargets)
      then {error = "no HTTP service named ${route.service} is published.";}
      else serviceTargets.${route.service}.${route.endpoint} or {error = "service ${route.service} does not publish endpoint ${route.endpoint}.";}
    else if route.backend != null && route.service == null && route.endpoint == "http"
    then
      if backendChecks.${route.backend} or false
      then {target = backends.${route.backend};}
      else {error = "unknown or invalid backend ${route.backend}.";}
    else {error = "select either a service (optionally with an endpoint) or a named backend.";};
  resolveSite = name: site: let
    names =
      lib.unique (builtins.filter (policy: policy != null)
        ([site.access.policy] ++ map (effectivePolicy site) (builtins.attrValues site.routes)));
    policies = lib.genAttrs names (access.resolvePolicy site);
    public = access.resolvePolicy site null;
    policyFor = policy:
      if policy == null
      then public
      else policies.${policy};
    rootPolicy = policyFor site.access.policy;
    routePolicies = lib.mapAttrs (_: route: policyFor (effectivePolicy site route)) site.routes;
    used = builtins.filter (policy: policy != null) (builtins.attrValues policies);
    claims = lib.unique (lib.concatMap (policy:
      map (path: {
        inherit path;
        inherit (policy) owner;
      })
      policy.paths)
    used);
    reservedPaths = lib.unique (map (claim: claim.path) claims);
    reserved = path: prefix: builtins.any (other: overlaps path prefix other true) reservedPaths;
    namespacesValid = builtins.all (claim:
      builtins.all (
        other:
          claim.owner == other.owner || !(overlaps claim.path true other.path true)
      )
      claims)
    claims;
    # Checking a mount's ancestors is sufficient to find subtree overlaps;
    # don't compare every mount with every other mount.
    prefixOwner = path: let
      parts = lib.splitString "/" (lib.removePrefix "/" path);
      parents =
        lib.genList (i: "/" + lib.concatStringsSep "/" (lib.take (i + 1) parts))
        (builtins.length parts - 1);
    in
      builtins.any (parent: (site.routes.${parent}.match or null) == "prefix") parents;
    targets = lib.mapAttrs (_: targetFor) site.routes;
    routeChecks =
      lib.mapAttrs (path: route: let
        result = targets.${path};
        origin = result.target.origin or null;
      in {
        assertion =
          !(result ? error)
          && validPath path
          && (origin == null || origin == site.origin)
          && (site.access.policy == null || effectivePolicy site route == site.access.policy)
          && routePolicies.${path} != null
          && !(reserved path (route.match == "prefix"))
          && !(builtins.any (redirect: covers path (route.match == "prefix") redirect.from) site.redirects)
          && !(prefixOwner path);
        message =
          "Website ${name} ${path}: "
          + (
            result.error or (
              if origin != null && origin != site.origin
              then "endpoint ${
                if route.service != null
                then "${route.service}.${route.endpoint}"
                else route.backend
              } requires origin ${origin}, but the site has origin ${site.origin}."
              else "check path, access policy and overlapping/reserved paths."
            )
          );
      })
      site.routes;
    render = path: route: let
      check = routeChecks.${path};
      resolved = assert lib.assertMsg check.assertion check.message;
        (builtins.removeAttrs targets.${path}.target ["origin"])
        // {
          inherit path;
          mode = "upstream";
          location =
            if route.match == "exact"
            then "= ${path}"
            else null;
          inherit (route) rateLimit;
          authRequest = routePolicies.${path}.auth;
          websiteMount = true;
        };
    in
      map (
        serverName:
          lib.nameValuePair "website-${builtins.hashString "sha256" (builtins.toJSON [name serverName path])}"
          (resolved // {inherit serverName;})
      )
      site.serverNames;
  in {
    rootValid = rootPolicy != null;
    authRequest = assert lib.assertMsg (rootPolicy != null) "Invalid website access policy on ${name}"; rootPolicy.auth;
    inherit reservedPaths;
    originBound =
      builtins.any (policy: policy.originBound) used
      || builtins.any (result: (result.target.origin or null) != null) (builtins.attrValues targets);
    credentialDirectories =
      lib.unique (builtins.filter (path: path != null)
        (map (policy: policy.credentialDirectory) used));
    nginxRoutes = lib.listToAttrs (lib.concatLists (lib.mapAttrsToList render site.routes));
    assertions =
      [
        {
          assertion = namespacesValid;
          message = "Website ${name}: different identities claim overlapping callback namespaces; reuse one identity per namespace.";
        }
        {
          assertion =
            lib.allUnique (map (redirect: redirect.from) site.redirects)
            && !(builtins.any (redirect: reserved redirect.from false) site.redirects);
          message = "Website ${name}: redirect conflicts with an authentication namespace.";
        }
      ]
      ++ builtins.attrValues routeChecks;
  };
in {
  assertions =
    lib.mapAttrsToList (name: valid: {
      assertion = valid;
      message = "Website backend ${name}: supply usable upstream destinations; HTTPS requires a CA bundle and verification hostname.";
    })
    backendChecks;
  inherit resolveSite;
}
