# Direct source trees only, not a second flake evaluator. Never resolve a
# checkout, indirect registry entry or unlocked input for interactive tools.
lockFile: let
  lock = builtins.fromJSON (builtins.readFile lockFile);
  inputs = lock.nodes.${lock.root}.inputs;
in
  name: let
    node = inputs.${name};
    pin = lock.nodes.${node}.locked;
  in
    if builtins.isString node && pin.type == "github" && pin ? rev && pin ? narHash && !(pin ? dir)
    then (builtins.fetchTree pin).outPath
    else throw "expected a direct, pinned GitHub source for `${name}`"
