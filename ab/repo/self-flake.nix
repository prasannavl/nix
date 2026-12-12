# Callers supply exactly one source. Reuse `self` inside flake outputs.
# A prepared export is a caller-owned input, not a fallback for a checkout.
{
  repoRoot ? null,
  preparedSource ? null,
}: let
  prepared = preparedSource != null;
  raw = toString (
    if prepared
    then preparedSource
    else repoRoot
  );
  root = toString (/. + builtins.unsafeDiscardStringContext raw);
  entries = builtins.readDir root;
  hasGit = entries ? ".git";
in
  if (repoRoot == null) == (preparedSource == null)
  then throw "ab.repo.flake.self: supply exactly one of repoRoot or preparedSource"
  else if builtins.match "/.*" raw == null
  then throw "ab.repo.flake.self: expected an absolute source root"
  else if !(builtins.pathExists "${root}/flake.nix")
  then throw "ab.repo.flake.self: expected flake.nix at ${root}"
  else if prepared && hasGit
  then throw "ab.repo.flake.self: preparedSource must be a Git-less prepared export; use repoRoot for a checkout"
  else if !prepared && !hasGit
  then throw "ab.repo.flake.self: expected a Git checkout at ${root}; supply an intentionally prepared export with preparedSource"
  else
    builtins.getFlake (builtins.flakeRefToString (
      if prepared
      then {
        type = "path";
        path = root;
      }
      else {
        type = "git";
        url = root;
      }
    ))
