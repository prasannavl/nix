{
  pkgs,
  ab,
}:
pkgs.runCommand "prism-llama-cpp-updater-test" {
  AB_UPDATE_IN_NIX_SHELL = "1";
  AB_UPDATE_UNIT = pkgs.lib.getExe (ab.repo.update.unit pkgs);
  nativeBuildInputs = [pkgs.gitMinimal pkgs.bash pkgs.coreutils pkgs.curl pkgs.jq pkgs.python3];
} ''
  mkdir -p repo/lib/ext/prism-llama-cpp/tests repo/ab/repo/update repo/tmp
  cp ${../update.sh} repo/lib/ext/prism-llama-cpp/update.sh
  cp ${./test_prism_llama_cpp_update.py} repo/lib/ext/prism-llama-cpp/tests/test_prism_llama_cpp_update.py
  cp ${ab.repo.update.support}/lib.sh repo/ab/repo/update/lib.sh
  cd repo
  git init -q
  touch flake.nix lib/ext/prism-llama-cpp/sources.nix
  python lib/ext/prism-llama-cpp/tests/test_prism_llama_cpp_update.py
  touch "$out"
''
