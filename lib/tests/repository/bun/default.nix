{pkgs}: let
  ab = (import ../../../../ab).core.mk {inherit pkgs;};
  example = ../../../../pkgs/examples/hello-node;
  exampleSrc = pkgs.lib.fileset.toSource {
    root = example;
    fileset = pkgs.lib.fileset.unions [(example + "/package.json") (example + "/index.js")];
  };
  manifests = pkgs.linkFarm "hello-bun-manifests" {
    "package.json" = example + "/package.json";
    "bun.lock" = ./bun.lock;
  };
  package = ab.build.bun {
    pname = "hello-bun";
    version = (pkgs.lib.importJSON (example + "/package.json")).version;
    src = pkgs.runCommand "hello-bun-source" {} ''
      mkdir "$out"
      cp ${exampleSrc}/{package.json,index.js} "$out/"
      cp ${./bun.lock} "$out/bun.lock"
    '';
    bunDepsSrc = manifests;
    bunDepsHash = "sha256-x+cuZit+NnHNNeoNwV5KIbwYWxmB6FzKF/CJqwOV3aI=";
    outputs = ["out" "cli"];
    __structuredAttrs = true;
    outputChecks = {
      out.allowedReferences = [];
      cli.allowedReferences = [pkgs.bun];
    };
    buildPhase = ''
      bun --no-install build index.js --target=browser --outfile=browser.js
      bun --no-install build index.js --target=bun --outfile=cli.js
    '';
    installPhase = ''
      mkdir -p "$out" "$cli/bin"
      sed '1{/^#!/d;}' browser.js > "$out/hello.js"
      { echo '#!${pkgs.lib.getExe pkgs.bun}'; sed '1{/^#!/d;}' cli.js; } > "$cli/bin/hello-bun"
      chmod +x "$cli/bin/hello-bun"
    '';
  };
  wrongIntegrity = pkgs.testers.testBuildFailure (package.overrideAttrs {
    postPatch = ''
      substituteInPlace bun.lock --replace-fail 'sha512-xceH' 'sha512-yceH'
    '';
    outputChecks = {}; # The failure log may refer to build inputs.
  });
in
  pkgs.runCommand "bun-repro" {
    nativeBuildInputs = [pkgs.bun pkgs.jq];
    passthru.bunDeps = package.bunDeps;
  } ''
    grep -F 'Bun dependency cache and bun.lock differ' ${wrongIntegrity}/testBuildFailure.log
    expected='Hello from pkgs/examples/hello-node'
    export HOME="$TMPDIR/home" BUN_INSTALL_CACHE_DIR="$TMPDIR/cache" NO_COLOR=1
    mkdir "$HOME" empty
    cd empty
    test "$(${package.cli}/bin/hello-bun)" = "$expected"
    test "$(bun --no-install ${package}/hello.js)" = "$expected"

    cp -L ${manifests}/{package.json,bun.lock} .
    if bun install --offline --frozen-lockfile --ignore-scripts >empty.log 2>&1; then
      echo "An empty cache satisfied the required dependency" >&2
      exit 1
    fi
    grep -F 'is not in the cache' empty.log

    test -n "$(find ${package.bunDeps}/cache -type f -name package.json -print -quit)"
    test -z "$(find ${package.bunDeps}/cache -type l -lname '/*' -print -quit)"
    cmp bun.lock ${package.bunDeps}/bun.lock
    mkdir -p "$BUN_INSTALL_CACHE_DIR"
    cp -R ${package.bunDeps}/cache/. "$BUN_INSTALL_CACHE_DIR"
    jq 'del(.dependencies.picocolors)' package.json > changed.json
    mv changed.json package.json
    if bun install --offline --frozen-lockfile --ignore-scripts >stale.log 2>&1; then
      echo "Frozen install accepted a changed manifest" >&2
      exit 1
    fi
    grep -F 'lockfile is frozen' stale.log
    touch "$out"
  ''
