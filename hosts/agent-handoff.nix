# Temporary build variants, not additional inventory or service owners.
outputs: let
  pair = name: installed: extraModules: let
    host = outputs.nixosConfigurations.${name};
    handoff = predecessor: publish:
      host.extendModules {
        modules = [{services.abird.az-agent.legacyHandoff = {inherit predecessor publish;};}] ++ extraModules;
      };
    bridge = handoff installed true;
  in {
    "${name}-bridge" = bridge;
    # Match the exact bridge without keeping its legacy view in the final closure.
    ${name} = handoff (builtins.unsafeDiscardStringContext (toString bridge.config.system.build.toplevel)) false;
  };

  # X2 generation 1016, L5 generation 250.
  variants =
    pair "pvl-x2" "/nix/store/vrdskcnwmrqvg8224fcqaqmqnjdmjjsa-nixos-system-pvl-x2-26.05.20261211.d80303f" []
    // pair "pvl-l5" "/nix/store/k8nr4v0yk6k97pp68bqpbrmvmmh1xbli-nixos-system-pvl-l5-26.05.20261211.d80303f" [
      # Keep operator sessions alive across both system PATH changes.
      {
        systemd.services = {
          pi-web.restartIfChanged = false;
          dsh-web.restartIfChanged = false;
        };
      }
    ];

  # Both Nixbot configuration names use the physical host's deployment identity.
  planFor = _: system:
    outputs.nixbot.plans.${system.config.networking.hostName} // {drvPath = system.config.system.build.toplevel.drvPath;};
in
  outputs
  // {
    nixosConfigurations = outputs.nixosConfigurations // variants;
    nixbot = outputs.nixbot // {plans = outputs.nixbot.plans // builtins.mapAttrs planFor variants;};
  }
