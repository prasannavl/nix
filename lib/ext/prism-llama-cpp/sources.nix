{
  prism-llama-cpp = {
    kind = "github-release";
    owner = "PrismML-Eng";
    repo = "llama.cpp";
    tagPrefix = "";
    # PrismML's rolling fork branch tag: the fork name plus the upstream
    # llama.cpp build it was cut from (b10709) and the fork commit prefix.
    version = "prism-b12368-cefef7c";
    # Release archives are flat directories of llama-server plus its shared
    # libraries, all linked with RUNPATH $ORIGIN. They are bind-mounted over a
    # container's /app rather than patched, so only the archive is pinned.
    assets = {
      rocm = {
        target = "bin-ubuntu-rocm-7.2-x64";
        hash = "sha256-rlirxobPuUM3mGWuIUthMPneKEtdEx1XOqB/4erQjsM=";
      };
      cuda = {
        target = "bin-linux-cuda-12.8-x64";
        hash = "sha256-BquxDapnerL5jLIyN6PY7zVlqnJxBoDZwQZZIBQC8+w=";
      };
    };
  };
}
