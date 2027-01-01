{
  inputSets,
  machineProfiles,
  mkNixosSystem,
  stacks,
  ...
}: let
  # Add hosts here as they move to 26.11. Unlisted hosts keep AZ's default.
  nextHosts = ["pvl-a1"];

  hosts = {
    pvl-a1.modules = [./pvl-a1];
    pvl-x2.modules = [./pvl-x2];
    pvl-l5.modules = [./pvl-l5];

    pvl-vlab = {
      machineProfile = machineProfiles.incusLxc;
      modules = [./pvl-vlab];
    };
    pvl-vlab-1 = {
      machineProfile = machineProfiles.incusLxc;
      modules = [./pvl-vlab-1];
    };
    pvl-vk = {
      machineProfile = machineProfiles.incusLxc;
      modules = [./pvl-vk];
    };
    pvl-vk-1 = {
      machineProfile = machineProfiles.incusLxc;
      modules = [./pvl-vk-1];
    };
  };
  mkPvlHost = hostName: args:
    mkNixosSystem (args
      // {
        inherit hostName;
        stack = stacks.pvl;
        inputSet =
          if builtins.elem hostName nextHosts
          then inputSets.next
          else inputSets.default;
      });
in
  assert builtins.all (name: builtins.hasAttr name hosts || throw "Unknown 26.11 host: ${name}") nextHosts;
    builtins.mapAttrs mkPvlHost hosts
