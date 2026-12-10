{
  pkgs,
  paths,
}: {
  root,
  fileset,
  localPackages ? [],
}: let
  inherit (pkgs) lib;
  locations = map (rel: root + "/${rel}") localPackages;
  selected = lib.fileset.toSource {
    root = root;
    fileset = lib.fileset.difference fileset (lib.fileset.unions locations);
  };
  installPackage = rel: let
    # Import the directory behind the checkout link into the store.
    directory = builtins.path {
      path = root + "/${rel}";
      name = builtins.baseNameOf rel;
    };
  in ''
    destination="$out"/${lib.escapeShellArg rel}
    mkdir -p -- "$(dirname "$destination")"
    cp -R -- ${directory}/. "$destination"
  '';
in
  assert lib.assertMsg (lib.all paths.isRepositoryPath localPackages)
  "ab.build.bun.source: local package paths must be relative to the project";
    if localPackages == []
    then selected
    else
      pkgs.runCommand "bun-project-source" {allowedReferences = [];} ''
        mkdir "$out"
        ${lib.concatMapStringsSep "\n" installPackage localPackages}
        cp -R -- ${selected}/. "$out/"
      ''
