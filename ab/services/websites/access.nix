{
  lib,
  nginx,
  settings,
  support,
  uauthInstances,
}: let
  policies = settings.policies;
  resolveIdentity = identity: let
    native = identity.uauthInstance;
    fact = uauthInstances.${native} or null;
    explicit = builtins.removeAttrs identity ["uauthInstance"];
  in
    if native == null
    then
      explicit
      // {
        upstream =
          if identity.upstream == null && identity.adapter == "oauth2-proxy"
          then nginx.authTransportOptions.upstream.default
          else identity.upstream;
      }
    else if
      identity.adapter
      != "uauth"
      || fact == null
      || builtins.any (value: value != null) [
        identity.upstream
        identity.publicOrigin
        identity.credentialDirectory
        identity.credentialIncludeFile
      ]
    then null
    else explicit // {inherit (fact) upstream publicOrigin credentialDirectory;};
  identities = lib.mapAttrs (_: resolveIdentity) settings.providers.identity;
  known = collection: name: kind:
    collection.${name} or (throw "Website access: unknown ${kind} ${name}");
  identityFor = policy: known identities policy.identity "identity";
  policyFor = name: known policies name "policy";
  validIdentity = identity:
    identity
    != null
    && support.validUpstream identity.upstream
    && (identity.externalScheme == null || identity.externalScheme == "https")
    && (
      if identity.adapter == "uauth"
      then
        identity.publicOrigin
        != null
        && support.httpsOriginHost identity.publicOrigin != null
        && identity.credentialDirectory != null
        && builtins.match "/run/uauth-[a-z][a-z0-9-]*" identity.credentialDirectory != null
        && (identity.credentialIncludeFile == null || identity.credentialIncludeFile == "${identity.credentialDirectory}/nginx-proxy.conf")
        && identity.resolver == null
        && identity.prefix == "/oauth2"
        && !identity.passHeaders
        && identity.clientMaxBodySize == null
      else
        identity.credentialDirectory
        == null
        && identity.credentialIncludeFile == null
        && identity.publicOrigin == null
        && builtins.match "/[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*" identity.prefix != null
    );
  identityChecks = lib.mapAttrs (_: validIdentity) identities;
  validPolicy = policy:
    (identityChecks.${policy.identity} or false)
    && (
      if (identityFor policy).adapter == "uauth"
      then policy.groups == []
      else policy.entitlement == null
    );
  policyChecks = lib.mapAttrs (_: validPolicy) policies;
  # A null result is invalid, not public. A public policy has an explicit
  # resolved record with auth = null.
  resolvePolicy = site: name:
    if name == null
    then {
      auth = null;
      owner = null;
      paths = [];
      credentialDirectory = null;
      originBound = false;
    }
    else if !(policyChecks.${name} or false)
    then null
    else let
      policy = policyFor name;
      identity = identityFor policy;
      native = settings.providers.identity.${policy.identity}.uauthInstance;
      originBound = identity.adapter == "uauth";
      auth =
        (builtins.removeAttrs identity ["adapter" "credentialDirectory"])
        // {
          provider = identity.adapter;
          allowedGroups = policy.groups;
          policy =
            if policy.entitlement == null
            then "approved"
            else policy.entitlement;
          externalScheme = "https";
          publicOrigin = site.origin;
          credentialIncludeFile =
            if originBound
            then "${identity.credentialDirectory}/nginx-proxy.conf"
            else null;
        };
    in
      if originBound && identity.publicOrigin != site.origin
      then null
      else {
        inherit auth originBound;
        inherit (identity) credentialDirectory;
        owner =
          if native == null
          then "named:${policy.identity}"
          else "uauth:${native}";
        paths = nginx.authNamespacePaths auth;
      };
in {
  assertions =
    lib.mapAttrsToList (name: identity: {
      assertion = identity;
      message = "Invalid website identity ${name}: check its endpoint, native instance reference or explicit origin/credential scope, and adapter-specific settings.";
    })
    identityChecks
    ++ lib.mapAttrsToList (name: policy: {
      assertion = policy;
      message = "Invalid website access policy ${name}: check the identity reference and provider-specific policy.";
    })
    policyChecks;
  inherit resolvePolicy;
}
