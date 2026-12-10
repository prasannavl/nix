{pkgs}:
pkgs.runCommand "website-telemetry-browser" {
  PLAYWRIGHT_BROWSERS_PATH = pkgs.playwright-driver.browsers;
  PLAYWRIGHT_MODULE = "${pkgs.playwright-test}/lib/node_modules/playwright";
} ''
  export HOME="$TMPDIR"
  # Chromium reports offline after BFCache restore on loopback alone. Give it
  # a non-loopback link without an uplink; leave the browser fixture unchanged.
  ${pkgs.util-linux}/bin/unshare --user --map-root-user --net -- bash -eu <<'SH'
  export PATH=${pkgs.iproute2}/bin:$PATH
  ip link set lo up
  ip link add fixture0 type dummy
  ip addr add 192.0.2.1/32 dev fixture0
  ip link set fixture0 up
  ${pkgs.lib.getExe pkgs.nodejs} ${../../../ab/core/packaging/web}/tests/telemetry.browser.mjs
  SH
  touch "$out"
''
