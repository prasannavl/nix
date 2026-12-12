{pkgs}:
pkgs.runCommand "prism-llama-cpp-updater-test" {
  nativeBuildInputs = [pkgs.bash pkgs.coreutils pkgs.curl pkgs.jq pkgs.python3];
} ''
  mkdir -p repo/lib/ext/prism-llama-cpp/tests repo/ab/repo/update repo/tmp
  cp ${../update.sh} repo/lib/ext/prism-llama-cpp/update.sh
  cp ${./test_prism_llama_cpp_update.py} repo/lib/ext/prism-llama-cpp/tests/test_prism_llama_cpp_update.py
  cp ${../../../../ab/repo/update/lib.sh} repo/ab/repo/update/lib.sh
  cd repo
  python lib/ext/prism-llama-cpp/tests/test_prism_llama_cpp_update.py
  touch "$out"
''
