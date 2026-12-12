{pkgs}: let
  inherit (pkgs.lib) fileset;
  source = fileset.toSource {
    root = ../.;
    fileset = fileset.unions [
      ../update.sh
      ../lib.sh
      ../helper.py
      ../images.py
      ../source_files.py
      ./policy.json
      (fileset.fileFilter (file: file.hasExt "py") ./.)
    ];
  };
  app = import ../. {
    inherit pkgs;
    policy = builtins.fromJSON (builtins.readFile ./policy.json);
    imageQuery = ./empty-images.nix;
  };
in {
  helper =
    pkgs.runCommand "repo-update-helper-test" {
      nativeBuildInputs = with pkgs; [bash coreutils findutils gitMinimal jq nix python3];
      NIX_REMOTE = "dummy://";
      NIX_CONFIG = "experimental-features = nix-command flakes";
      PYTHONDONTWRITEBYTECODE = "1";
    } ''
      python -m unittest discover -s ${source}/tests -p 'test_update*.py'
      touch "$out"
    '';
  images =
    pkgs.runCommand "podman-image-updater-test" {
      nativeBuildInputs = [pkgs.gitMinimal pkgs.python3];
      PYTHONDONTWRITEBYTECODE = "1";
    } ''
      python ${source}/tests/test_podman_image_updater.py
      touch "$out"
    '';
  runtime = import ./runtime.nix {inherit pkgs app;};
}
