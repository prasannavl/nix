{
  repoSource,
  userData ? import ../users/userdata.nix,
  userProfilesRoot ? ../users,
}: let
  ab = import ../ab;
  systemComponent = ab.system;
  # Repository shipping policy: validate names without following symlinks or
  # changing the source used to evaluate the target configurations.
  forbidden = rel: name:
    builtins.elem name [".git" ".direnv" "result"]
    || builtins.match "result-.*" name != null
    || rel == "tmp"
    || builtins.match "data/secrets/.*\\.key" rel != null;
  validate = dir: prefix: let
    entries = builtins.readDir dir;
  in
    builtins.all (name: let
      rel = prefix + name;
    in
      if forbidden rel name
      then throw "installer source: refusing to ship ${rel}; prepare an authorized source before evaluating the image"
      else if entries.${name} == "directory"
      then validate (dir + "/${name}") (rel + "/")
      else true) (builtins.attrNames entries);
  validatedSource = assert validate repoSource ""; repoSource;

  moduleFor = installerArgs @ {installerUsers ? {}, ...}: moduleArgs @ {
    inputs,
    lib,
    modulesPath,
    pkgs,
    ...
  }: let
    userProfiles = lib.filterAttrs (_: profile: profile != null) (builtins.listToAttrs (
      map
      (userName: let
        profilePath = userProfilesRoot + "/${userName}/default.nix";
      in {
        name = userName;
        value =
          if builtins.pathExists profilePath
          then import profilePath
          else null;
      })
      (builtins.attrNames installerUsers)
    ));
    module = systemComponent.installer.module (
      installerArgs
      // {
        repoSource = validatedSource;
        inherit userData userProfiles;
        storageOverrideRepoPath = "ab/system/installer/storage-override.nix";
      }
    );
  in
    module (
      moduleArgs
      // {
        inherit inputs modulesPath pkgs;
      }
    );
in {
  inherit moduleFor;
}
