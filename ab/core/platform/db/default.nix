{...}: let
  bun = id: dialect: serviceBinding: {
    inherit id dialect serviceBinding;
    target = "bunHttp";
    package = ./js;
  };
  worker = {
    id,
    dialect,
    defaultBinding,
    section,
    localId,
    manifest,
  }: {binding ? defaultBinding}:
    assert builtins.isString binding
    && builtins.match "[A-Za-z_][A-Za-z0-9_]*" binding != null
    || throw "ab.platform.db.${id}: binding must be an identifier"; {
      inherit id dialect binding;
      target = "cloudflareWorker";
      package = ./js;
      cloudflare = {inherit defaultBinding section localId manifest;};
    };
in {
  bunPostgres = {}: bun "bunPostgres" "postgres" "urlFile";
  bunSqlite = {}: bun "bunSqlite" "sqlite" "sqliteFile";
  d1 = worker {
    id = "d1";
    dialect = "sqlite";
    defaultBinding = "DB";
    section = "d1_databases";
    localId = key: let
      part = start: length: builtins.substring start length key;
    in
      builtins.concatStringsSep "-" [
        (part 0 8)
        (part 8 4)
        "4${part 13 3}"
        "8${part 17 3}"
        (part 20 12)
      ];
    manifest = {
      binding,
      name,
      migrationsDir,
    }: {
      id,
      databaseName ? name,
    }:
      assert migrationsDir != null || throw "ab.platform.db.d1: missing migrations for '${binding}'";
      assert builtins.match "[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}" id
      != null
      || throw "ab.platform.db.d1: invalid database UUID for '${binding}'"; {
        binding = binding;
        database_id = id;
        database_name = databaseName;
        migrations_dir = "./${migrationsDir}";
      };
  };
  hyperdrivePostgres = worker {
    id = "hyperdrivePostgres";
    dialect = "postgres";
    defaultBinding = "HYPERDRIVE";
    section = "hyperdrive";
    localId = key: key;
    manifest = {binding, ...}: {id}:
      assert builtins.match "[[:xdigit:]]{32}" id
      != null
      || throw "ab.platform.db.hyperdrivePostgres: invalid Hyperdrive ID for '${binding}'"; {inherit binding id;};
  };
}
