{
  pkgs,
  ab,
}:
pkgs.runCommand "pi-updater-test" {
  nativeBuildInputs = [pkgs.bash pkgs.jq pkgs.nix pkgs.python3];
  NIX_REMOTE = "dummy://";
  NIX_CONFIG = "experimental-features = nix-command flakes";
} ''
  mkdir -p suite/lib/ext/pi/tests suite/ab/repo/update
  cp ${../update.sh} suite/lib/ext/pi/update.sh
  cp ${./test_update.py} suite/lib/ext/pi/tests/test_update.py
  cp ${ab.repo.update.support}/lib.sh suite/ab/repo/update/lib.sh
  cp ${ab.repo.update.support}/staged-package.nix suite/ab/repo/update/staged-package.nix
  python suite/lib/ext/pi/tests/test_update.py -v
  touch "$out"
''
