{
  defaultPkgs,
  deriveProjectName,
  deriveProjectPath,
  inferBuildSrc,
  mkProjectApp,
  mkWebDerivation,
  wirePassthru,
}: {
  pkgs ? defaultPkgs,
  build,
  src ? inferBuildSrc build,
  pname ? deriveProjectName src,
  projectPath ? deriveProjectPath src,
  devRoot ? "site",
  devPort ? "8080",
  devBind ? "127.0.0.1",
  extraDevShellPackages ? [pkgs.python3],
  extraPassthru ? {},
  enableLint ? true,
  enableLintFix ? true,
  ...
} @ args: let
  dev = mkProjectApp pkgs {
    name = "${pname}-dev";
    description = "Run the ${pname} static web development server";
    projectPath = projectPath;
    runtimeInputs = [pkgs.python3];
    text = ''
      root="${devRoot}"
      port="${devPort}"
      bind="${devBind}"

      if [ "$#" -gt 0 ]; then
        root="$1"
        shift
      fi

      cd "$root"
      exec python -m http.server "$port" --bind "$bind" "$@"
    '';
  };
  project = mkWebDerivation (
    (builtins.removeAttrs args ["devRoot" "devPort" "devBind" "extraPassthru"])
    // {inherit pkgs src pname projectPath extraDevShellPackages enableLint enableLintFix;}
  );
in
  wirePassthru project ({dev = dev;} // extraPassthru)
