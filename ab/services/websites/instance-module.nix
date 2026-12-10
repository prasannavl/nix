# Connect named packages, their local processes and their published website routes.
{
  lib,
  instances,
  connectionsModule,
}: {
  servicesPath,
  defaults ? {},
  unitName ? name: "website-${name}",
}: {
  config,
  options,
  ...
}: let
  cfg = lib.getAttrFromPath servicesPath config;
  hasWebsites = lib.hasAttrByPath (servicesPath ++ ["websites" "enabledSites"]) options;
  model = instances.resolve {
    selection = instances.select cfg.websites.instances;
    enabledSites = cfg.websites.enabledSites or {};
    inherit (cfg.connections) nodePreloads reservedListeners;
    inherit defaults unitName;
  };
in {
  imports = [(connectionsModule {optionPath = servicesPath ++ ["connections"];})];

  options = lib.setAttrByPath servicesPath {
    websites.instances = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {inherit (instances) options;});
      default = {};
      description = "Named, independently activated websites, APIs and collectors.";
    };
    websites.sites = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
        config = lib.optionalAttrs hasWebsites {routes = model.routesFor name;};
      }));
    };
  };

  config = lib.mkMerge [
    (lib.setAttrByPath servicesPath {
      websites = lib.optionalAttrs hasWebsites {
        inherit (model) sites;
        instanceNames = builtins.attrNames model.sites;
      };
      inherit (model) connections;
    })
    {
      systemd.services = model.services;
      assertions =
        model.assertions
        ++ lib.optional (!hasWebsites && model.sites != {}) {
          assertion = false;
          message = "Static instances ${lib.concatStringsSep ", " (builtins.attrNames model.sites)} require the website module under ${lib.showOption (servicesPath ++ ["websites"])}.";
        };
    }
  ];
}
