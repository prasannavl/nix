{
  lib,
  support,
}: let
  isLocal = entry: entry.address == null && entry.port == null;
  validExplicit = entry:
    entry.address
    != null
    && support.privateIPv4Type.check entry.address
    && builtins.isInt entry.port
    && entry.port >= 1
    && entry.port <= 65535;
  options = {
    address = lib.mkOption {
      type = lib.types.nullOr support.privateIPv4Type;
      default = null;
      description = "Explicit private collector IPv4; omit both address and port to use the local service.";
    };
    port = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = "Explicit private collector port, paired with address.";
    };
  };
  select = named: name:
    if name == "local"
    then {
      address = null;
      port = null;
    }
    else named.${name} or null;
in {
  inherit select;
  named = adapter: named: {
    options = {
      endpoints = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule {inherit options;});
        default = {};
        description = "Named remote private collector endpoints; local refers to the separately enabled local service.";
      };
    };
    assertions =
      lib.mapAttrsToList (name: entry: {
        assertion =
          name
          != "local"
          && builtins.match "[a-z][a-z0-9-]*" name != null
          && validExplicit entry;
        message = "${adapter} endpoint ${name}: declare a private address and port; local is reserved.";
      })
      named;
  };
  forLocal = local: let
    resolve = entry:
      if isLocal entry
      then {inherit (local) address port;}
      else {inherit (entry) address port;};
  in {
    inherit isLocal resolve options;
    validDeclaration = entry: isLocal entry || validExplicit entry;
    valid = entry: (isLocal entry && local.enable && validExplicit (resolve entry)) || validExplicit entry;
  };
}
