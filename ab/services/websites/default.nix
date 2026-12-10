# Website declarations and their projection into nginx configuration.
{
  lib,
  nginx,
  support,
}: let
  schema = import ./options.nix {inherit lib nginx;};
  resolve = import ./resolve.nix {
    inherit lib nginx support;
    inherit (schema) backendOptions;
  };
  requestPolicy = import ./request-policy.nix {
    inherit lib;
    modes = nginx.requestTelemetryModes;
  };
  # Only members of a hostname group inherit its other names as aliases.
  aliasesFor = origin: names: let
    host = support.httpsOriginHost origin;
  in
    lib.optionals (builtins.elem host names) (lib.remove host names);
  instances = import ./instances.nix {
    inherit aliasesFor lib support;
    inherit (schema) siteOptions routeOptions;
    inherit (schema.backendOptions) clientMaxBodySize;
  };
  connectionsModule = import ./connections.nix {
    lib = lib;
    inherit (schema) backendOptions;
  };
in {
  inherit (schema) options siteOptions routeOptions backendOptions;
  inherit aliasesFor resolve connectionsModule;
  instances = instances // {module = import ./instance-module.nix {inherit lib instances connectionsModule;};};
  module = import ./module.nix {inherit lib resolve schema support requestPolicy;};
  requestBindings = requestPolicy.bindings;
}
