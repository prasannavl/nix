{pkgs}: {
  policy,
  container,
}: let
  python = pkgs.python3.withPackages (ps: [ps.scramp]);
  inventory = pkgs.writeText "postgres-database-inventory.json" (builtins.toJSON {
    inherit (policy) databases roles managedDatabases managedRoles globalConnections;
  });
in
  pkgs.writeShellApplication {
    name = "abird-postgres-reconcile";
    runtimeInputs = [pkgs.podman];
    text = ''
      exec ${pkgs.lib.getExe python} ${./reconcile.py} ${inventory} "$@" -- podman exec -i ${pkgs.lib.escapeShellArg container} psql
    '';
  }
