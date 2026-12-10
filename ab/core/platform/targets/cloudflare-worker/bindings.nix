{
  lib,
  name,
  routes,
}: let
  groups = builtins.groupBy (route: route.database.binding) (lib.filter (route: route.database != null) routes);
  names = builtins.attrNames groups;
  single =
    if builtins.length names == 1
    then builtins.head names
    else null;

  describe = binding: declarations: let
    inherit (builtins.head declarations) database migrations;
    inherit (database) cloudflare;
    sameResource = route: route.database.id == database.id && route.migrations == migrations;
    migrationsDir =
      if migrations == null
      then null
      else if single != null
      then "migrations"
      else "migrations/${binding}";
    # workerd keys local storage by ID. Keep distinct bindings isolated.
    key =
      if single != null
      then "00000000000000000000000000000000"
      else builtins.substring 0 32 (builtins.hashString "sha256" (builtins.toJSON [name binding]));
  in
    assert lib.assertMsg (binding != "ASSETS") "cloudflareWorker: invalid resource binding '${binding}'";
    assert lib.assertMsg (lib.all sameResource declarations) "cloudflareWorker: conflicting declarations for binding '${binding}'"; {
      inherit migrations migrationsDir;
      inherit (cloudflare) section;
      local.id = cloudflare.localId key;
      project = cloudflare.manifest {
        inherit binding migrationsDir;
        name =
          if single != null
          then name
          else "${name}-${binding}";
      };
    };

  resources = lib.mapAttrs describe groups;
  bySection = builtins.groupBy (binding: resources.${binding}.section) names;
in {
  single = single;
  defaults = lib.mapAttrs (_: resource: resource.local) resources;
  migrations = lib.filter (r: r.migrations != null) (builtins.attrValues resources);
  manifest = {
    bindings,
    vars,
  }:
    assert lib.assertMsg (builtins.attrNames bindings == names) "cloudflareWorker: supply one ID per declared binding";
    assert lib.assertMsg (lib.all (key: !(builtins.hasAttr key vars)) (["ASSETS"] ++ names))
    "cloudflareWorker: variable name collides with a resource binding";
      lib.mapAttrs (_: sectionBindings: map (binding: resources.${binding}.project bindings.${binding}) sectionBindings) bySection;
}
