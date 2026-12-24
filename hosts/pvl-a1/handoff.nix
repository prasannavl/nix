# Temporary build variants, not additional inventory or service owners.
outputs: let
  a1 = outputs.nixosConfigurations.pvl-a1;
  handoff = predecessor: publish:
    a1.extendModules {
      modules = [{services.abird.az-agent.legacyHandoff = {inherit predecessor publish;};}];
    };

  # Pin generation 1218. Retirement compares the exact bridge path without
  # making its legacy view a runtime dependency of the final system.
  bridge = handoff "/nix/store/a3clj1xzhnsq2gpzqhs0yx5ciqpxnv6k-nixos-system-pvl-a1-26.05.20261211.d80303f" true;
  variants = {
    pvl-a1-bridge = bridge;
    pvl-a1 = handoff (builtins.unsafeDiscardStringContext (toString bridge.config.system.build.toplevel)) false;
  };

  # Nixbot plans by configuration name, even for --nix-config. Both variants
  # retain the same authority and deployment identity.
  planFor = _: system:
    outputs.nixbot.plans.pvl-a1 // {drvPath = system.config.system.build.toplevel.drvPath;};
in
  outputs
  // {
    nixosConfigurations = outputs.nixosConfigurations // variants;
    nixbot = outputs.nixbot // {plans = outputs.nixbot.plans // builtins.mapAttrs planFor variants;};
  }
