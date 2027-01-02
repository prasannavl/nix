{
  machineProfiles,
  mkNixosSystem,
  stacks,
  ...
}: let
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
      });
in
  builtins.mapAttrs mkPvlHost hosts
