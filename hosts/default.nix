{
  machineProfiles,
  mkNixosSystem,
  stacks,
  ...
}: let
  mkPvlHost = args:
    mkNixosSystem (args // {stack = stacks.pvl;});
  # Installed authorities only. New machines use AZ's canonical root.
  # Remove each binding only with its offline state and backup cutover.
  retainedAgent.services.abird.az-agent.stateDirectory = "/var/lib/abird-host-agent";
in {
  pvl-a1 = mkPvlHost {
    hostName = "pvl-a1";
    modules = [./pvl-a1 retainedAgent];
  };

  pvl-x2 = mkPvlHost {
    hostName = "pvl-x2";
    modules = [./pvl-x2 retainedAgent];
  };

  pvl-l5 = mkPvlHost {
    hostName = "pvl-l5";
    modules = [./pvl-l5 retainedAgent];
  };

  pvl-vlab = mkPvlHost {
    hostName = "pvl-vlab";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vlab retainedAgent];
  };

  pvl-vlab-1 = mkPvlHost {
    hostName = "pvl-vlab-1";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vlab-1 retainedAgent];
  };

  pvl-vk = mkPvlHost {
    hostName = "pvl-vk";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vk retainedAgent];
  };

  pvl-vk-1 = mkPvlHost {
    hostName = "pvl-vk-1";
    machineProfile = machineProfiles.incusLxc;
    modules = [./pvl-vk-1 retainedAgent];
  };
}
