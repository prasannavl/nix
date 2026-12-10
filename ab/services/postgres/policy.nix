{lib}: {
  declarations,
  registry,
  defaultAuth ? {method = "cert";},
  clusterConnections ? {},
  reservedDatabases ? [],
  reservedRoles ? [],
}: let
  require = condition: message:
    if condition
    then true
    else throw "PostgreSQL policy: ${message}";
  fields = context: allowed: value:
    assert require (builtins.isAttrs value && lib.all (key: builtins.elem key allowed) (builtins.attrNames value)) "unknown fields in ${context}"; value;
  name = value:
    builtins.isString value
    && builtins.match "[a-z_][a-z0-9_]{0,62}" value != null
    && !(lib.hasPrefix "pg_" value)
    && !(builtins.elem value ["all" "sameuser" "samerole" "samegroup" "replication" "public"]);
  databaseName = value: name value && !(builtins.elem value ["postgres" "template0" "template1"]);
  roleName = value: name value && value != "postgres";
  schemaName = value: (name value || value == "public") && value != "information_schema";
  names = predicate: values: builtins.isList values && lib.all predicate values && lib.allUnique values;
  joinUnique = left: right:
    assert require (lib.intersectLists (builtins.attrNames left) (builtins.attrNames right) == []) "duplicate database declaration"; left // right;
  databases = lib.foldl' joinUnique {} (map (fragment: (fields "declaration" ["databases"] fragment).databases) declarations);
  endpoint = service:
    assert require (builtins.hasAttr service registry.services) "unknown source service ${service}"; registry.endpointForService service;
  cidr = address:
    assert require (builtins.isString address && builtins.match "[0-9a-fA-F:.]+" address != null) "invalid endpoint address"; "${address}/${
      if lib.hasInfix ":" address
      then "128"
      else "32"
    }";
  runtimeFile = path: builtins.isString path && lib.hasPrefix "/run/" path && !lib.hasInfix "\n" path && !lib.hasInfix "/../" path;
  normalizeAuth = context: managed: value: let
    auth = fields context ["method" "clientcert" "identity" "passwordFile" "passwordUrlFile"] (defaultAuth // value);
    method = auth.method;
    clientcert = auth.clientcert or null;
    identity = auth.identity or null;
    passwordFile = auth.passwordFile or null;
    passwordUrlFile = auth.passwordUrlFile or null;
    password = method == "scram-sha-256";
  in
    assert require (builtins.elem method ["cert" "scram-sha-256" "trust"]) "unsupported authentication in ${context}";
    assert require (clientcert == null || (method != "cert" && builtins.elem clientcert ["verify-ca" "verify-full"])) "invalid clientcert in ${context}";
    assert require (method != "trust" || clientcert != null) "TCP trust requires a client certificate in ${context}";
    assert require (identity == null || (method == "cert" && builtins.isString identity && builtins.match "[A-Za-z0-9_@.-]+" identity != null)) "invalid certificate identity in ${context}";
    assert require (
      if managed && password
      then (passwordFile != null) != (passwordUrlFile != null)
      else passwordFile == null && passwordUrlFile == null
    ) "SCRAM credential source in ${context}";
    assert require (lib.all runtimeFile (lib.filter (x: x != null) [passwordFile passwordUrlFile])) "credentials must be runtime files in ${context}"; {
      inherit method clientcert identity passwordFile passwordUrlFile;
    };
  connection = db: managed: role: raw: let
    spec = fields "connection ${db}/${role}" ["from" "auth"] raw;
    from = fields "source ${db}/${role}" ["services"] spec.from;
    services = from.services;
    auth = normalizeAuth "${db}/${role}" managed (spec.auth or {});
  in
    assert require (
      if managed
      then roleName role
      else name role || role == "postgres"
    ) "invalid role ${role}";
    assert require (names builtins.isString services && services != []) "connection ${db}/${role} needs explicit source services"; {
      inherit role auth;
      addresses = lib.unique (map (service: cidr (endpoint service).address) services);
    };
  normalizeDb = db: raw: let
    spec = fields "database ${db}" ["owner" "connections" "schemas" "extensions" "locale" "provision" "grants"] raw;
    owner = spec.owner;
    connections = lib.mapAttrs (connection db true) (spec.connections or {});
    schemas = lib.mapAttrs (schema: value: let
      s = fields "schema ${db}/${schema}" ["owner"] value;
    in
      assert require (schemaName schema && roleName s.owner) "invalid schema ownership ${db}/${schema}"; s) (spec.schemas or {});
    extensions = spec.extensions or [];
    locale = spec.locale or null;
    provision = spec.provision or true;
    objectName = value:
      builtins.isString value
      && builtins.match "[a-z_][a-z0-9_]*\\.([a-z_][a-z0-9_]*|\\*)" value != null
      && schemaName (builtins.head (lib.splitString "." value));
    grants = lib.mapAttrs (role: rawGrant: let
      grant = fields "grants ${db}/${role}" ["select" "insert" "update" "delete" "sequenceUsage"] rawGrant;
    in
      assert require (builtins.hasAttr role connections && role != owner && !(builtins.elem role (map (s: s.owner) (builtins.attrValues schemas)))) "grant requires a distinct admitted non-owner role";
      assert require (lib.all (names objectName) (builtins.attrValues grant)) "invalid object grant ${db}/${role}"; grant) (spec.grants or {});
  in
    assert require (databaseName db && roleName owner) "invalid database or owner ${db}";
    assert require (builtins.isBool provision) "invalid provision flag ${db}";
    assert require (locale == null || (builtins.isString locale && builtins.match "[A-Za-z0-9_.@-]+" locale != null)) "invalid locale ${db}";
    assert require (names (x: builtins.isString x && builtins.match "[a-z][a-z0-9_-]*" x != null) extensions) "invalid extensions ${db}"; {
      inherit owner connections schemas extensions locale provision grants;
    };
  normalized = lib.mapAttrs normalizeDb databases;
  dbRoles = db: lib.unique ([db.owner] ++ builtins.attrNames db.connections ++ map (s: s.owner) (builtins.attrValues db.schemas));
  managedRoles = lib.unique (reservedRoles ++ lib.concatMap dbRoles (builtins.attrValues normalized));
  managedDatabases = lib.unique (reservedDatabases ++ builtins.attrNames normalized);
  active = lib.filterAttrs (_: db: db.provision) normalized;
  activeRoles = lib.unique (lib.concatMap dbRoles (builtins.attrValues active));
  connections = lib.concatMap (db: map (c: c // {database = db;}) (builtins.attrValues active.${db}.connections)) (builtins.attrNames active);
  globals = lib.mapAttrsToList (role: raw: let
    spec = fields "cluster connection ${role}" ["databases" "from" "auth"] raw;
    targets = spec.databases;
    c = connection "cluster" false role (removeAttrs spec ["databases"]);
  in
    assert require (!(builtins.elem role managedRoles)) "cluster access overlaps managed role ${role}";
    assert require (targets == "all" || (names (x: databaseName x || x == "postgres") targets && targets != [])) "invalid cluster database selector";
      c
      // {
        database =
          if targets == "all"
          then "all"
          else lib.concatStringsSep "," targets;
      })
  clusterConnections;
  # One SQL identity has one credential, even when admitted to multiple databases.
  roleSpec = role: let
    admissions = builtins.filter (c: c.role == role) connections;
    passwords = lib.unique (map (c: {
      inherit (c.auth) passwordFile passwordUrlFile;
      database =
        if c.auth.passwordUrlFile == null
        then null
        else c.database;
    }) (builtins.filter (c: c.auth.method == "scram-sha-256") admissions));
  in
    assert require (builtins.length passwords <= 1) "conflicting credentials for role ${role}"; {
      login = admissions != [];
      password =
        if passwords == []
        then null
        else builtins.head passwords;
    };
  roles = lib.genAttrs activeRoles roleSpec;
  render = c: let
    mapName =
      "abird_"
      + builtins.substring 0 24 (builtins.hashString "sha256" (builtins.toJSON {
        inherit (c) database role;
        identity = c.auth.identity;
      }));
    options =
      lib.optional (c.auth.clientcert != null) "clientcert=${c.auth.clientcert}"
      ++ lib.optional (c.auth.identity != null) "map=${mapName}";
  in {
    hba = map (source: lib.concatStringsSep " " (["hostssl" c.database c.role source c.auth.method] ++ options)) c.addresses;
    ident = lib.optional (c.auth.identity != null) "${mapName} ${c.auth.identity} ${c.role}";
  };
  rendered = map render (globals ++ connections);
  deny =
    lib.concatMap (role: ["host all ${role} all reject" "local all ${role} reject"]) managedRoles
    ++ lib.concatMap (db: ["host ${db} all all reject" "local ${db} all reject"]) managedDatabases;
in
  assert require (names databaseName reservedDatabases && names roleName reservedRoles) "invalid reservations";
  assert require (lib.all roleName managedRoles) "invalid managed role";
    builtins.deepSeq {
      inherit normalized roles;
      globals = globals;
      rendered = rendered;
    } {
      databases = normalized;
      inherit roles managedRoles managedDatabases;
      globalConnections = globals;
      hba = lib.concatStringsSep "\n" (lib.concatMap (r: r.hba) rendered ++ deny);
      ident = lib.concatStringsSep "\n" (lib.unique (lib.concatMap (r: r.ident) rendered));
    }
