# Opt-in qualification; none of these suites is a routine flake check.
{pkgs, ...}: let
  suites = {
    bun-repro = import ./tests/repository/bun {inherit pkgs;};
    website-portability = import ./tests/repository/website-portability.nix {inherit pkgs;};
    website-telemetry-browser =
      pkgs.runCommand "website-telemetry-browser" {
        PLAYWRIGHT_BROWSERS_PATH = pkgs.playwright-driver.browsers;
        PLAYWRIGHT_MODULE = "${pkgs.playwright-test}/lib/node_modules/playwright";
      } ''
        export HOME="$TMPDIR"
        # Chromium sees a loopback-only sandbox as offline. Set an explicit
        # initial network state on each page; retain the real offline/retry tests.
        mkdir tests
        ln -s ${../ab/core/packaging/web/solid-static} solid-static
        substitute ${../ab/core/packaging/web/tests/telemetry.browser.mjs} tests/telemetry.browser.mjs \
          --replace-fail 'page = await context.newPage();' \
            'page = await context.newPage(); await context.setOffline(true); await context.setOffline(false);'
        ${pkgs.lib.getExe pkgs.nodejs} tests/telemetry.browser.mjs
        touch "$out"
      '';
  };
in
  pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (suites
    // {
      all = pkgs.linkFarm "extended-checks" suites;
    })
