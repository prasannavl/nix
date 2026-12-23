{
  prism-llama-cpp = {
    kind = "github-release";
    owner = "PrismML-Eng";
    repo = "llama.cpp";
    tagPrefix = "";
    # PrismML's rolling fork branch tag: the fork name plus the upstream
    # llama.cpp build it was cut from (b10709) and the fork commit prefix.
    version = "prism-b12389-d9963a7";
    # Release archives are flat directories of llama-server plus its shared
    # libraries, all linked with RUNPATH $ORIGIN. They are bind-mounted over a
    # container's /app rather than patched, so only the archive is pinned.
    assets = {
      rocm = {
        target = "bin-ubuntu-rocm-7.2-x64";
        hash = "sha256-m6yxpkzKG3ot5x/z0F8vhxzq7uQbLC13+oJtB0a1OvI=";
      };
      cuda = {
        target = "bin-linux-cuda-12.8-x64";
        hash = "sha256-W2kQwB2qLQ7As15T5RKr2BMrrocjLZAzGVQV3kC7cn0=";
      };
    };
  };
}
