{
  pkgs,
  compatibilityDate,
  flags,
}: {
  name,
  assets,
  routes,
  apiPrefix,
  apiNotFound,
}: let
  inherit (pkgs) lib;
  # The uploaded script only depends on the selected routes and logical binding names.
  worker = import ./router.nix {inherit pkgs routes apiPrefix apiNotFound;};
  resources = import ./bindings.nix {inherit lib name routes;};
  extraPaths = lib.filter (path: !lib.hasPrefix apiPrefix path) (map (route: route.path) routes);
  assetManifest =
    {
      binding = "ASSETS";
      directory = "./assets";
      run_worker_first = lib.unique (["${apiPrefix}*"] ++ extraPaths);
    }
    // lib.optionalAttrs (assets ? htmlHandling) {html_handling = assets.htmlHandling;}
    // lib.optionalAttrs (assets ? notFoundHandling) {not_found_handling = assets.notFoundHandling;};
  build = currentBindings: vars: let
    withBindings = {
      bindings ? currentBindings,
      vars ? {},
    }:
      build bindings vars;
    bindingManifest = resources.manifest {
      bindings = currentBindings;
      vars = vars;
    };
    manifest = pkgs.writeText "wrangler.json" (builtins.toJSON ({
        inherit name vars;
        main = "worker/index.js";
        base_dir = "./worker";
        compatibility_date = compatibilityDate;
        compatibility_flags = flags;
        no_bundle = true;
        assets = assetManifest;
      }
      // bindingManifest));
  in
    assert builtins.deepSeq bindingManifest true;
      pkgs.runCommand "${name}-worker" {
        allowedReferences = [];
        passthru =
          {withBindings = withBindings;}
          // lib.optionalAttrs (resources.single != null) {
            withBinding = {vars ? {}, ...} @ settings:
              withBindings {
                vars = vars;
                bindings.${resources.single} = removeAttrs settings ["vars"];
              };
          };
      } ''
        mkdir -p "$out/assets" "$out/worker"
        cp -r ${assets.root}/. "$out/assets/"
        chmod u+w "$out/assets"
        install -m444 ${worker} "$out/worker/index.js"
        install -m444 ${manifest} "$out/wrangler.json"
        ${lib.optionalString (assets ? headers) ''install -m444 ${assets.headers} "$out/assets/_headers"''}
        ${lib.optionalString (assets ? redirects) ''install -m444 ${assets.redirects} "$out/assets/_redirects"''}
        ${lib.concatMapStringsSep "\n" (resource: ''
            mkdir -p "$out/${resource.migrationsDir}"
            install -m444 ${resource.migrations}/*.sql "$out/${resource.migrationsDir}/"
          '')
          resources.migrations}
      '';
in
  build resources.defaults {}
