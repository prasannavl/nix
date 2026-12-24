{
  pkgs,
  ab,
}: let
  lib = pkgs.lib;
  expected = pkgs.callPackage ../. {};
  # Capture constructor arguments; never execute the service helper.
  stalwart =
    (ab.services.mk {
      pkgs =
        pkgs
        // {
          writeShellApplication = args: args;
        };
    }).stalwart;
  apply = stalwart.mkApplyScript {
    cliPackage = expected;
    configHostPath = "/fixture/config.json";
    dataDir = "/fixture/data";
    image = "fixture/stalwart:unused";
    planHostPath = "/fixture/plan.json";
  };
in
  assert lib.assertMsg (pkgs.stalwart-cli.drvPath == expected.drvPath)
  "Stalwart CLI must use the repository pin";
  assert lib.assertMsg (apply.runtimeEnv.STALWART_CLI_BIN == "${expected}/bin/stalwart-cli")
  "Stalwart helper must select the pinned CLI";
    pkgs.runCommand "stalwart-cli-selection-test" {} ''
      cli=${lib.getExe expected}
      test "$("$cli" --version)" = "stalwart-cli ${expected.version}"

      # Parse the helper's command forms. Trailing --help stops before I/O;
      # the negative control detects a CLI that ignores preceding arguments.
      parse() { "$cli" "$@" --help >/dev/null; }
      if parse query Domain --invalid-fixture-option 2>/dev/null; then exit 1; fi
      parse query Domain --where name=cli.example.test --fields id,name,description --json
      parse get Domain fixture-id --fields dnsZoneFile --json
      parse apply --file fixture.ndjson --dry-run
      parse query Account --where name=fixture-user --where domainId=fixture-id --fields id,name,roles --json
      parse create Account/User --json '{}' --no-color
      parse update Account fixture-id --json '{}' --no-color
      parse delete Account --ids fixture-id --no-color
      touch "$out"
    ''
