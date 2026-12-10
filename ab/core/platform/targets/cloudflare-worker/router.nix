{
  pkgs,
  routes,
  apiPrefix,
  apiNotFound,
}: let
  inherit (pkgs) lib;
  json = builtins.toJSON;
  numbered = lib.imap0 (i: route: route // {symbol = "route${toString i}";}) routes;
  imports = map (r: "import ${r.symbol} from ${json "${r.entry}"};") numbered;
  dispatch = map (r: let
    db = r.database;
    # Product entries use stable binding names; deployments may choose their own.
    internal = db.cloudflare.defaultBinding;
    env =
      if db == null || db.binding == internal
      then "env"
      else "{ ...env, [${json internal}]: env[${json db.binding}] }";
  in "case ${json r.path}: return ${r.symbol}.fetch(request, ${env}, context);")
  numbered;
  source = pkgs.writeText "worker-router.mjs" ''
    ${lib.concatStringsSep "\n" imports}
    export default {
      fetch(request, env, context) {
        const path = new URL(request.url).pathname;
        switch (path) {
          ${lib.concatStringsSep "\n" dispatch}
        }
        if (path.startsWith(${json apiPrefix})) {
          return new Response(${json apiNotFound.body}, {status: 404, headers: ${json ({"cache-control" = "no-store";} // apiNotFound.headers or {})}});
        }
        return env.ASSETS.fetch(request);
      }
    };
  '';
in
  pkgs.runCommand "worker-router.js" {nativeBuildInputs = [pkgs.esbuild];} ''
    # Imported modules already use the Workerd export conditions. Preserve runtime imports.
    esbuild ${source} --bundle --format=esm --platform=neutral --target=es2022 \
      --packages=external --minify --legal-comments=none --outfile="$out"
  ''
