{
  pkgs,
  paths,
  validateStaticRoot,
}: {
  name,
  inputs,
  requiredPages ? ["index.html"],
  postCompose ? "",
  nativeBuildInputs ? [],
  meta ? {},
}: let
  lib = pkgs.lib;
  validEntry = entry: paths.isRepositoryPath entry && !lib.hasInfix "\\" entry;
  validInput = input:
    builtins.isAttrs input
    && input ? package
    && builtins.removeAttrs input ["package" "include"] == {}
    && lib.isDerivation input.package
    && (
      (input.include or "all")
      == "all"
      || (builtins.isList input.include
        && input.include != []
        && builtins.all validEntry input.include)
    );
  manifest = pkgs.writeText "static-root-manifest.json" (builtins.toJSON {
    inputs =
      map (input: {
        package = toString input.package;
        include = input.include or "all";
      })
      inputs;
  });
in
  assert lib.assertMsg (inputs != [] && builtins.all validInput inputs)
  "ab.web.static.compose: inputs accept only package and optional include (all or non-empty canonical entries)";
  assert lib.assertMsg (builtins.all validEntry requiredPages)
  "ab.web.static.compose: requiredPages must be canonical relative file paths";
    pkgs.runCommand name {
      nativeBuildInputs = [pkgs.python3] ++ nativeBuildInputs;
      allowedReferences = [];
      inherit meta postCompose;
    } ''
      python3 ${./compose.py} compose "$out" ${manifest}
      # Whole subtrees retain their read-only store modes during copying.
      ${lib.optionalString (postCompose != "") ''chmod -R u+w "$out"''}
      runHook postCompose
      ${validateStaticRoot} "$out" ${lib.escapeShellArgs requiredPages}
    ''
