{
  pkgs,
  buildBun,
  source,
  paths,
}: {
  root,
  sourceFiles,
  bunDepsHash,
  dependencyFiles ? [],
  localPackages ? [],
  outputDir ? "dist",
  checkScripts ? [],
  meta ? {},
}: let
  inherit (pkgs) lib;
  inherit (lib) fileset;
  manifest = lib.importJSON (root + "/package.json");
  lockedInputs = [(root + "/package.json") (root + "/bun.lock")] ++ dependencyFiles;
  projectSource = files:
    source {
      inherit root localPackages;
      fileset = fileset.unions files;
    };
in
  assert lib.assertMsg (paths.isRepositoryPath outputDir)
  "ab.build.bun.webStatic: outputDir must be a relative directory inside the project";
    buildBun {
      pname = manifest.name;
      inherit (manifest) version;
      inherit bunDepsHash;
      src = projectSource (lockedInputs ++ sourceFiles);
      bunDepsSrc = projectSource lockedInputs;
      allowedReferences = [];
      doCheck = checkScripts != [];
      checkPhase = ''
        runHook preCheck
        ${lib.concatMapStringsSep "\n" (script: "bun run ${lib.escapeShellArg script}") checkScripts}
        runHook postCheck
      '';
      installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        cp -r -- ${lib.escapeShellArg "${outputDir}/."} "$out/"
        runHook postInstall
      '';
      meta = {inherit (pkgs.bun.meta) platforms;} // meta;
    }
