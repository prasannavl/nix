{
  lib,
  bundle,
  buildWithWrangler,
}: {
  pname,
  site,
  entries,
  preBuild ? "",
  check ? "",
}: let
  names = builtins.attrNames entries;
  compile = name:
    bundle {
      entry = entries.${name};
      output = ".worker-scripts/${name}.js";
    };
in
  assert lib.assertMsg (names != [] && lib.all (name: builtins.match "[a-zA-Z0-9][a-zA-Z0-9._-]*" name != null) names)
  "cloudflareWorker.scripts: entries require non-empty script names without path separators";
    buildWithWrangler {
      inherit pname site preBuild;
      inherit (site) src;
      buildPhase = ''
        runHook preBuild
        mkdir .worker-scripts
        ${lib.concatMapStringsSep "\n" compile names}
        runHook postBuild
      '';
      doCheck = check != "";
      checkPhase = ''
        runHook preCheck
        ${check}
        runHook postCheck
      '';
      installPhase = ''
        runHook preInstall
        cp -r .worker-scripts "$out"
        runHook postInstall
      '';
      allowedReferences = [];
    }
