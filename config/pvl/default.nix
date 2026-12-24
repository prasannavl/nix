{
  ab,
  accountData,
}: let
  registry = import ./registry.nix {inherit (ab.stack) registry;};
in
  ab.stack.config.prebuiltFamily {
    stacks = {
      pvl = import ./stacks/pvl.nix {inherit accountData registry;};
      "pvl-dev" = import ./stacks/pvl-dev.nix {inherit accountData registry;};
    };
  }
