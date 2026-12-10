# Extend named deployments with collector selection and explicit subscriptions.
{
  lib,
  adapters,
  websites,
  resolveInstances,
}: {servicesPath}: {
  config,
  options,
  ...
}: let
  services = lib.getAttrFromPath servicesPath config;
  providers = builtins.filter (name: lib.hasAttrByPath (servicesPath ++ [name "localEndpoint"]) options) (builtins.attrNames adapters);
  analytics = resolveInstances {
    selection = websites.instances.select services.websites.instances;
    sources = services.websites.pageSources or {};
    localCollectors = lib.genAttrs providers (name: services.${name}.localEndpoint);
  };
in {
  options = lib.setAttrByPath (servicesPath ++ ["websites" "instances"]) (lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {inherit (analytics) options;});
  });

  config =
    {
      inherit (analytics) assertions;
    }
    // lib.setAttrByPath servicesPath (analytics.collectorSettings
      // lib.optionalAttrs (providers != [] && lib.hasAttrByPath (servicesPath ++ ["websites" "pageSources"]) options) {
        websites.sites = lib.mapAttrs (_: bindings: {inherit bindings;}) analytics.pageBindings;
      });
}
