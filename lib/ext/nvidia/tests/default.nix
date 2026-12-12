{pkgs}:
pkgs.runCommand "nvidia-updater-test" {
  nativeBuildInputs = [pkgs.bash pkgs.gitMinimal pkgs.jq pkgs.python3];
} ''
  mkdir -p lib/ext/nvidia/tests ab/repo/update/tests
  cp ${../update.sh} lib/ext/nvidia/update.sh
  cp ${./test_nvidia_update.py} lib/ext/nvidia/tests/test_nvidia_update.py
  cp ${../../../../ab/repo/update/update.sh} ab/repo/update/update.sh
  cp ${../../../../ab/repo/update/lib.sh} ab/repo/update/lib.sh
  cp ${../../../../ab/repo/update/helper.py} ab/repo/update/helper.py
  cp ${../../../../ab/repo/update/source_files.py} ab/repo/update/source_files.py
  cp ${../../../../ab/repo/update/tests/policy.json} ab/repo/update/tests/policy.json
  cp ${../../../../ab/repo/update/tests/empty-images.nix} ab/repo/update/tests/empty-images.nix
  chmod u+w lib/ext/nvidia/update.sh
  patchShebangs lib/ext/nvidia/update.sh
  python lib/ext/nvidia/tests/test_nvidia_update.py
  touch "$out"
''
