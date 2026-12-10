# Publish each relative hostname on this placement's tunnel with the shared
# OAuth gate. Its exact origin is also registered with the identity provider.
{
  validation,
  domain,
  existingDomains,
  services,
}: let
  inherit (validation) isDnsName toLower;
  inherit (validation.mk "protected ingress") mergeUniqueAttrs require uniqueStrings;
  existingHosts = map toLower (builtins.concatLists (builtins.attrValues existingDomains));
  labelsFor = service: let
    labels = uniqueStrings "${service} hostnames" services.${service};
    bind = label: let
      host = "${label}.${domain}";
    in
      assert require (builtins.match "[a-z0-9-]+" label != null && isDnsName host) "invalid hostname label '${label}'";
      assert require (!(existingDomains ? ${label}) && !builtins.elem (toLower host) existingHosts) "'${label}' conflicts with a registered hostname group"; {
        ${label} = service;
      };
  in
    assert require (labels != []) "'${service}' needs at least one hostname"; map bind labels;
  bindings = assert require (builtins.isAttrs services) "expected a mapping from services to hostname labels";
    mergeUniqueAttrs "hostname labels" (builtins.concatMap labelsFor (builtins.attrNames services));
in {
  domains = builtins.mapAttrs (label: _: ["${label}.${domain}"]) bindings;
  proxies =
    builtins.mapAttrs (label: service: {
      inherit service;
      domain = label;
      upstream.host = "domain";
      policy = {
        auth = "edge";
        csp = "upstream";
      };
    })
    bindings;
}
