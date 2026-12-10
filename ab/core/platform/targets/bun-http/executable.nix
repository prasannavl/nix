{
  pkgs,
  installBin,
}: {
  pname,
  version,
  src,
  entry,
  database ? null,
  migrations ? null,
  nativeInstallCheckInputs ? [],
  installCheck ? null,
  passthru ? {},
  meta ? {},
}: let
  inherit (pkgs) lib;
in
  assert lib.assertMsg (database == null || database.target == "bunHttp") "bunHttp.executable needs a native database adapter";
  assert lib.assertMsg (migrations == null || (database != null && builtins.match "[a-z][a-z0-9_-]*" database.dialect != null))
  "bunHttp.executable needs a database with a named dialect for SQL migrations";
    pkgs.stdenvNoCC.mkDerivation {
      inherit pname version src nativeInstallCheckInputs;
      strictDeps = true;
      nativeBuildInputs = [pkgs.bun];
      buildInputs = [pkgs.bun];
      allowedReferences = [pkgs.bun];
      buildPhase = ''
        runHook preBuild
        ${lib.optionalString (database != null) ''
          mkdir -p node_modules/@abird
          cp -r ${database.package} node_modules/@abird/platform-db
        ''}
        bun build --target=bun --outfile=bundle.mjs ${lib.escapeShellArg entry}
        # Entrypoints may be plain modules without a shebang.
        { echo '#!${lib.getExe pkgs.bun}'; sed '1{/^#!/d;}' bundle.mjs; } > server.mjs
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        ${installBin {
          name = pname;
          entry = "server.mjs";
        }}
        ${lib.optionalString (migrations != null) ''
          install -d "$out/db/${database.dialect}"
          install -m444 ${migrations}/*.sql "$out/db/${database.dialect}/"
        ''}
        runHook postInstall
      '';
      doInstallCheck = installCheck != null;
      installCheckPhase = lib.optionalString (installCheck != null) ''
        runHook preInstallCheck
        ${installCheck}
        runHook postInstallCheck
      '';
      passthru =
        passthru
        // {migrations = migrations;}
        // lib.optionalAttrs (database != null) {
          websiteDatabase = database.serviceBinding;
          websiteRequiresDatabase = true;
        };
      meta = {mainProgram = pname;} // meta;
    }
