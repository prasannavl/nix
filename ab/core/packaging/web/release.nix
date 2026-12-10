{lib}: {
  site,
  target ? null,
  publish ? {},
}: let
  select = name: selection: let
    route = site.routes.${name} or (throw "ab.web.release: unknown route '${name}'");
    database = selection.database or null;
    label = "ab.web.release: route '${name}'";
    resolve = adapter: implementation: let
      entry = implementation.${adapter.id} or (throw "${label} has no qualified '${adapter.id}' entry");
    in
      builtins.seq entry {
        inherit name entry database;
        inherit (route) path;
        migrations = implementation.migrations or null;
      };
  in
    assert lib.assertMsg (builtins.removeAttrs selection ["database"] == {}) "${label} has unknown resource options";
    assert lib.assertMsg (validPath route.path) "${label} needs an exact absolute URL path";
      if database == null
      then assert lib.assertMsg (!(route ? stores)) "${label} requires a database"; resolve target route
      else
        assert lib.assertMsg (database.target == target.id) "${label} cannot run ${database.id} on ${target.id}";
        assert lib.assertMsg (route ? stores) "${label} does not declare storage";
          resolve database (route.stores.${database.dialect} or (throw "${label} has no ${database.dialect} store"));
  routes = lib.mapAttrsToList select publish;
  paths = map (route: route.path) routes;
  # Match exact URL path segments, including percent-encoded octets. Reject normalized dot segments.
  validPath = path:
    builtins.isString path
    && builtins.match "/([/A-Za-z0-9._~!$&'()+,;=:@-]|%[[:xdigit:]]{2})*" path != null
    && !lib.hasInfix "//" path
    && lib.all (segment: let
      dots = builtins.replaceStrings ["%2e"] ["."] (lib.toLower segment);
    in
      dots != "." && dots != "..") (lib.splitString "/" path);
  apiPrefix = site.apiPrefix or "/api/";
in
  if target == null
  then
    assert lib.assertMsg (publish == {}) "ab.web.release: publishing routes requires an execution target";
      site.static
  else
    assert lib.assertMsg (validPath apiPrefix && lib.hasSuffix "/" apiPrefix) "ab.web.release: apiPrefix needs an absolute directory path";
    assert lib.assertMsg (lib.allUnique paths) "ab.web.release: two routes share a path";
      target.release {
        inherit routes apiPrefix;
        inherit (site) name;
        assets = (site.assets or {}) // {root = site.static;};
        apiNotFound = site.apiNotFound or {body = "Not Found";};
      }
