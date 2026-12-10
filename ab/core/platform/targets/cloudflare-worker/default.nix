{
  pkgs,
  buildBun,
}: let
  compatibilityDate = "2026-05-15";
  # Credentials come from invocation bindings. pg must not consult PG* environment variables.
  flags = ["nodejs_compat" "nodejs_compat_do_not_populate_process_env"];
  inherit (pkgs) lib;
  linux = pkgs.stdenv.hostPlatform.isLinux;

  # The standalone Sites build and the packaged Worker checks both use the site's locked Wrangler.
  buildWithWrangler = {site, ...} @ args:
    buildBun (builtins.removeAttrs args ["site"]
      // {
        inherit (site) version bunDepsSrc bunDepsHash;
        bun = site.bun or pkgs.bun;
        nativeBuildInputs = lib.optional linux pkgs.patchelf ++ (args.nativeBuildInputs or []);
        env =
          {
            WRANGLER_SEND_METRICS = "false";
            CLOUDFLARE_CF_FETCH_ENABLED = "false";
          }
          // lib.optionalAttrs linux {
            LD_LIBRARY_PATH = lib.makeLibraryPath [pkgs.stdenv.cc.cc.lib];
          }
          // (args.env or {});
        preBuild =
          lib.optionalString linux ''
            workerd=$(bun -p 'require("node:module").createRequire(require.resolve("wrangler"))("workerd").default')
            patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} "$workerd"
          ''
          + (args.preBuild or "");
      });

  bundle = {
    entry,
    output,
  }: "bun ${./bundle.mjs} ${pkgs.lib.escapeShellArgs ([entry output compatibilityDate] ++ flags)}";
in {
  id = "cloudflareWorker";
  inherit bundle;
  scripts = import ./scripts.nix {inherit lib bundle buildWithWrangler;};
  release = import ./release.nix {inherit pkgs compatibilityDate flags;};
  test = import ./tests/check.nix {inherit lib buildWithWrangler;};
}
