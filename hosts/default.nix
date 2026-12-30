{
  machineProfiles,
  mkNixosSystem,
  stacks,
  ...
}: let
  mkPvlHost = args:
    mkNixosSystem (args // {stack = stacks.pvl;});
  # Keep L5 at its installed path until it moves with az agent relocate.
  retainedAgent.services.abird.az-agent.stateDirectory = "/var/lib/abird-host-agent";
in {
  pvl-a1 = mkPvlHost {
    hostName = "pvl-a1";
    modules = [./pvl-a1];
  };

  pvl-x2 = mkPvlHost {
    hostName = "pvl-x2";
    modules = [./pvl-x2];
  };

  pvl-l5 = mkPvlHost {
    hostName = "pvl-l5";
    modules = [./pvl-l5 retainedAgent];
  };

  pvl-vlab = mkPvlHost {
    hostName = "pvl-vlab";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vlab];
  };

  pvl-vlab-1 = mkPvlHost {
    hostName = "pvl-vlab-1";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vlab-1];
  };

  pvl-vk = mkPvlHost {
    hostName = "pvl-vk";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vk];
  };

  pvl-vk-1 = mkPvlHost {
    hostName = "pvl-vk-1";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vk-1];
  };
}
