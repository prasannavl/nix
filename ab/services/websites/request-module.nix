# Connect per-site request choices to the nginx collector on the origin.
{
  servicesPath,
  additionalHosts ? [],
  additionalRequestsActive ? false,
}: {
  ab,
  config,
  lib,
  ...
}: let
  cfg = lib.getAttrFromPath servicesPath config;
  inherit (ab.services) websites;
  policy = websites.requestBindings {
    selection = websites.instances.select cfg.websites.instances;
    inherit (cfg) websites;
    inherit additionalHosts additionalRequestsActive;
    observability = cfg.observability.nginx;
  };
in {
  options = lib.setAttrByPath servicesPath {
    observability.nginx = policy.collectorOptions;
    websites.instances = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.observability.requests = policy.instanceOption;
      });
    };
    websites.sites = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.bindings.vector.requests = policy.siteOption;
      });
    };
  };

  config = lib.mkMerge [
    {inherit (policy) assertions;}
    (lib.setAttrByPath servicesPath {
      websites.instances = lib.mkDefault {};
      websites.sites = policy.siteBindings;
      observability.nginx.requests.sites = policy.overrides;
    })
  ];
}
