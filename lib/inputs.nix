# File-based callers do not receive flake inputs. Only resolve direct pins.
let
  lock = builtins.fromJSON (builtins.readFile ../flake.lock);
  resolve = name: key: let
    node = lock.nodes.${key};
    pin = node.locked;
    source = builtins.getFlake (builtins.flakeRefToString pin);
  in
    if !(builtins.isString key && pin ? rev && pin ? narHash)
    then throw "Expected a direct revision and NAR hash for ${name}"
    else if node.flake or true
    then assert source.narHash == pin.narHash; source
    else builtins.fetchTree pin;
in
  builtins.mapAttrs resolve lock.nodes.${lock.root}.inputs
