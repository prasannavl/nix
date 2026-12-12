# Repository adapter: project evaluated declarations into editable inventory.
cfgs:
builtins.mapAttrs (_: cfg: {
  hostName = cfg.config.networking.hostName;
  stackName = cfg._module.specialArgs.stack.stackName or "";
  repoSource = toString cfg._module.specialArgs.inputs.self.outPath;
  definitions =
    map (definition: {
      file = definition.file;
      instances = builtins.mapAttrs (_: stack: builtins.attrNames (stack.instances or {})) definition.value;
    })
    cfg.options.services."podman-compose".definitionsWithLocations;
  podmanSources = builtins.mapAttrs (_: stack:
    builtins.mapAttrs (_: inst: let
      source = inst.renderedSource or inst.source;
    in {
      source =
        if builtins.isPath source
        then builtins.readFile source
        else source;
      sourcePath =
        if builtins.isPath inst.source
        then toString inst.source
        else null;
      imageUpdateHolds = inst.imageUpdateHolds or {};
    })
    stack.instances)
  cfg.config.services."podman-compose";
})
cfgs
