{
  pkgs,
  ab,
}: let
  repo = ../../../../..;
in
  pkgs.runCommand "update-helper-repository-test" {
    nativeBuildInputs = [pkgs.nix pkgs.python3];
    AZ_UPDATE_SUPPORT = ab.repo.update.support;
    NIX_REMOTE = "dummy://";
    PYTHONDONTWRITEBYTECODE = "1";
  } ''
    python ${repo}/lib/tests/repository/pvl/update/test_update_helper_repository.py
    touch "$out"
  ''
