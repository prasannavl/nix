# A detached package author selects a native executable or a Worker artifact
# from the same route declarations. No deployment credentials or account IDs.
{pkgs}: let
  core = import ../../../ab/core;
  ab = core.mk {inherit pkgs;};
  inherit (ab.platform) db target;
  migrations = pkgs.writeTextDir "0001.sql" "create table notes (message text not null);";
  native = target.bunHttp.executable {
    pname = "read-notes";
    version = "1";
    src = pkgs.writeTextDir "main.mjs" ''
      import { openBunSqlite } from '@abird/platform-db/bun-sqlite';
      const db = openBunSqlite(process.env.SQLITE_PATH);
      console.log(db.first('select message from notes', []).message);
      db.close();
    '';
    entry = "main.mjs";
    database = db.bunSqlite {};
    inherit migrations;
  };
  sqlite = {
    bunSqlite = native;
    d1 = pkgs.writeText "count-notes.mjs" ''
      export default {
        async fetch(request, env) {
          if (request.method === 'POST') await env.DB.prepare("insert into notes values ('ok')").run();
          return Response.json(await env.DB.prepare('select count(*) as n from notes').first('n'));
        },
      };
    '';
    inherit migrations;
  };
  site = {
    name = "portable-notes";
    static = pkgs.writeTextDir "index.html" "notes";
    routes = {
      current = {
        path = "/api/current";
        stores.sqlite = sqlite;
      };
      archive = {
        path = "/api/archive";
        stores.sqlite = sqlite;
      };
    };
  };
  release = target: publish: ab.web.release {inherit site target publish;};
  select = binding: {database = db.d1 {inherit binding;};};
  worker = release target.cloudflareWorker {
    current = select "CURRENT";
    archive = select "ARCHIVE";
  };
  bindings = {
    CURRENT.id = "00000000-0000-0000-0000-000000000001";
    ARCHIVE.id = "00000000-0000-0000-0000-000000000002";
  };
  deployed = worker.withBindings {inherit bindings;};
  vars.MODE = "test";
  rejects = result: !(builtins.tryEval result.outPath).success;
in
  assert (ab.web.release {inherit site;}) == site.static;
  assert (release target.bunHttp {current.database = db.bunSqlite {};}) == native;
  assert native.websiteDatabase == "sqliteFile";
  assert (deployed.withBindings {inherit vars;}).outPath == (worker.withBindings {inherit bindings vars;}).outPath;
  assert rejects (worker.withBindings {bindings = {inherit (bindings) CURRENT;};});
  assert rejects (release target.cloudflareWorker {absent = {};});
  assert rejects (release target.cloudflareWorker {current = {};});
  assert rejects (release target.bunHttp {current = select "CURRENT";});
    pkgs.runCommand "website-portability-test" {
      nativeBuildInputs = [pkgs.jq pkgs.nodejs pkgs.sqlite];
      # nixpkgs installs Wrangler and its matching Miniflare as workspace packages.
      NODE_PATH = "${pkgs.wrangler}/lib/packages";
      WRANGLER_SEND_METRICS = "false";
      CLOUDFLARE_CF_FETCH_ENABLED = "false";
    } ''
      export SQLITE_PATH="$PWD/fixture.sqlite"
      sqlite3 "$SQLITE_PATH" < ${native}/db/sqlite/0001.sql
      sqlite3 "$SQLITE_PATH" "insert into notes values ('ok');"
      test "$(${pkgs.lib.getExe native})" = ok

      cmp ${deployed}/assets/index.html ${site.static}/index.html
      cmp ${deployed}/worker/index.js ${worker}/worker/index.js
      # Unbound local releases must also get a distinct workerd storage ID per binding.
      jq -e '([.d1_databases[].database_id] | unique | length) == 2' ${worker}/wrangler.json
      jq -e '(.d1_databases | map({key: .binding, value: .database_id}) | from_entries) == ${builtins.toJSON (builtins.mapAttrs (_: v: v.id) bindings)}' ${deployed}/wrangler.json
      for dir in $(jq -r '.d1_databases[].migrations_dir' ${deployed}/wrangler.json); do
        cmp "${deployed}/$dir/0001.sql" ${migrations}/0001.sql
      done

      export HOME="$TMPDIR"
      node ${./website-portability.mjs} ${deployed} ${../../../ab/core/platform/targets/cloudflare-worker/tests/packaged-worker.mjs}
      touch "$out"
    ''
