{pkgs}: let
  abLib = import ../.;
  core = abLib.core;
  ab = core.mk {pkgs = pkgs;};
  dependency = pkgs.hello // {path = throw "withDeps interpreted a derivation as a constructor";};
  values = ab.package.withDeps {
    dependency = dependency;
    optional = null;
    record = {path = "data, not a constructor";};
    unused = throw "withDeps forced an unused dependency";
  } (resolved: builtins.removeAttrs resolved ["unused"]);
  scopedPkgs = pkgs // {scopeMarker = "same-package-context";};
  scope = core.packageScope {pkgs = scopedPkgs;};
  project = core.project {};
  packageFile = ./fixtures/package-scope/dependent.nix;
  direct = scope.callPackage packageFile {};
  child = project.packageFor {
    pkgs = scopedPkgs;
    packageFile = packageFile;
  };
  repository =
    (abLib.withRepository {
      root = ./.;
      manifest.packages.dependent = packageFile;
    }).repo.packagesFor
    scopedPkgs;
  expectedContext = ["build" "flake" "nixos" "package" "platform" "tasks" "toolchains" "web"];
  rejects = value: !(builtins.tryEval (builtins.deepSeq value true)).success;
  publish = packages: ((abLib.withRepository {
      root = ./.;
      manifest = {packages = packages;};
    }).repo.packagesFor
    scopedPkgs);
  first = ./fixtures/package-scope/base.nix;
  second = packageFile;
  collisions = [
    (publish {
      a = {
        path = first;
        aliases = ["b"];
      };
      b = second;
    }).packages
    (publish {
      a = {
        path = first;
        aliases = ["same" "same"];
      };
    }).packages
    (publish {
      a = {
        path = first;
        aliases = ["same"];
      };
      b = {
        path = second;
        aliases = ["same"];
      };
    }).packages
    (publish {
      a = {
        path = first;
        toolingPackages.b = [];
      };
      b = second;
    }).stdPackages
    (publish {
      a = {
        path = first;
        toolingPackages.same = [];
      };
      b = {
        path = second;
        toolingPackages.same = [];
      };
    }).toolingPackages
    (publish {
      a = {
        path = first;
        rootApp = true;
        apps.a = [];
      };
    }).rootApps
    (publish {
      a = {
        path = first;
        apps.same = [];
      };
      b = {
        path = second;
        apps.same = [];
      };
    }).rootApps
  ];
  valid = publish {
    a = {
      path = first;
      aliases = ["alias"];
      rootApp = true;
      apps.named = [];
      toolingPackages.tool = [];
    };
    b = second;
  };
  override = scope.callPackage packageFile {dependency = pkgs.hello;};
  sourceOnly = scope.callPackage packageFile {dependency = null;};
  isolatedCore = import (builtins.path {
    path = ../core;
    name = "ab-core-extraction-test";
  });
  isolated = isolatedCore.mk {pkgs = pkgs;};
  nativeTool = isolated.platform.target.bunHttp.executable {
    pname = "stateless-entry";
    version = "1";
    src = pkgs.writeTextDir "main.ts" ''console.log("ready");'';
    entry = "main.ts";
  };
  startup = "window.ready = true;";
  inlineScript = ''<script id="startup">${startup}</script>'';
  startupAsset = "setup-${builtins.hashString "sha256" startup}.js";
  staticFamily = pkgs.runCommand "fixture-static-family" {} ''
    mkdir -p "$out/assets"
    printf '%s\n' '${inlineScript}' '<script src="/assets/main.js"></script><script src="/docs/generated.js"></script>' > "$out/index.html"
    printf main > "$out/assets/main.js"
  '';
  staticProduct = pkgs.runCommand "fixture-static-product" {} ''
    mkdir -p "$out/docs" "$out/assets"
    printf '%s\n' '${inlineScript}' '<script src="../assets/extra.js"></script>' > "$out/docs/index.html"
    printf extra > "$out/assets/extra.js"
    printf excluded > "$out/not-selected.html"
  '';
  composed = isolated.web.static.compose {
    name = "fixture-static-root";
    inputs = [
      {
        package = staticFamily;
        include = ["index.html" "assets/main.js"];
      }
      {
        package = staticProduct;
        include = ["docs" "assets/extra.js"];
      }
    ];
    requiredPages = ["index.html" "docs/index.html"];
    postCompose = ''
      printf generated > "$out/docs/generated.js"
      printf '%s\n' '<script src="generated.js"></script>' >> "$out/docs/index.html"
      ${isolated.web.tools.externalizeInlineScript} "$out" --id startup --prefix setup
    '';
  };
  webArgs = {
    src = ./fixtures;
    projectPath = "fixtures";
    devShellPackages = [pkgs.hello];
    lintParts = [];
    lintCommands = ["test -f package-scope/base.nix"];
  };
  webTools = isolated.web.devTools webArgs;
  wired = isolated.package.wire composed (webTools // {checks = webTools.checks // {site = staticFamily;};});
  web = isolated.build.web (webArgs // {build = composed;});
  overriddenWebArgs = {
    build = composed;
    inherit (webArgs) src projectPath;
    pkgs = pkgs // {mkShell = _: pkgs.hello;};
  };
  staticWeb = isolated.build.staticWeb (overriddenWebArgs // {extraPassthru.dev = staticProduct;});
in
  assert wired.devShell.drvPath == web.devShell.drvPath;
  assert wired.checks.lint.drvPath == web.checks.lint.drvPath;
  assert wired.pkgOps.path == webArgs.projectPath;
  assert wired.pkgOps.checks.lint.command == builtins.head webArgs.lintCommands;
  assert wired.checks.site.drvPath == staticFamily.drvPath;
  assert (isolated.build.web overriddenWebArgs).devShell.drvPath == pkgs.hello.drvPath;
  assert staticWeb.devShell.drvPath == pkgs.hello.drvPath;
  assert staticWeb.dev.drvPath == staticProduct.drvPath;
  assert rejects
  (isolated.web.static.compose {
    name = "unknown-static-key";
    inputs = [
      {
        package = staticFamily;
        includes = ["docs"];
      }
    ];
  }).drvPath;
  assert values.dependency.drvPath == pkgs.hello.drvPath;
  assert values.optional == null;
  assert values.record.path == "data, not a constructor";
  assert direct.drvPath == child.drvPath;
  assert direct.drvPath == repository.packages.dependent.drvPath;
  assert direct.dependency.contextNames == expectedContext;
  assert direct.dependency.marker == "same-package-context";
  assert (scope.pkgs.callPackage first {}).drvPath == (scope.callPackage first {}).drvPath;
  assert override.dependency.drvPath == pkgs.hello.drvPath;
  assert sourceOnly.dependency == null;
  assert builtins.all rejects collisions;
  assert valid.packages.alias.drvPath == valid.packages.a.drvPath;
  assert valid.rootApps.named.drvPath == valid.packages.a.drvPath;
  assert valid.stdPackages.tool.drvPath == valid.packages.a.drvPath;
    pkgs.runCommand "ab-package-contracts-test" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      test "$(${pkgs.lib.getExe nativeTool})" = ready
      test "$(cat ${composed}/${startupAsset})" = '${startup}'
      for page in ${composed}/index.html ${composed}/docs/index.html; do
        grep -Fq 'src="/${startupAsset}"' "$page"
      done
      test "$(cat ${composed}/assets/main.js)" = main
      test "$(cat ${composed}/assets/extra.js)" = extra
      test "$(cat ${composed}/docs/generated.js)" = generated
      test -f ${composed}/docs/index.html
      test ! -e ${composed}/not-selected.html
      PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=${../core/packaging/web} \
        python3 -m unittest discover -s ${../core/packaging/web/tests} -p test_compose.py -v

      mkdir -p bin "shared files"
      printf '%s\n' '#!${pkgs.runtimeShell}' 'echo hello' > "shared files/hello"
      ${ab.package.installBin {
        entry = "shared files/hello";
        name = "greet";
      }}
      test "$(readlink "$out/bin/greet")" = "../shared files/hello"
      test "$("$out/bin/greet")" = hello

      cp "shared files/hello" bin/hello
      ${ab.package.installBin {
        entry = "bin/hello";
        name = "hello";
      }}
      test -f "$out/bin/hello" && test ! -L "$out/bin/hello"
    ''
