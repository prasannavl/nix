{
  aws-lc,
  fetchFromGitHub,
  git,
  lib,
  libgit2,
  oniguruma,
  pkg-config,
  rustPlatform,
  unixtools,
  zlib,
}: let
  source = (import ./sources.nix).tuicr;
  # Nixpkgs 26.11's Cargo setup hook requires system libraries.
  useSystemLibs = lib.versionAtLeast lib.trivial.release "26.11";
in
  rustPlatform.buildRustPackage {
    pname = "tuicr";
    version = source.version;

    src = fetchFromGitHub {
      owner = source.owner;
      repo = source.repo;
      rev = source.rev;
      hash = source.hash;
    };

    cargoHash = source.cargoHash;

    nativeBuildInputs = lib.optional useSystemLibs pkg-config;
    buildInputs = lib.optionals useSystemLibs [aws-lc libgit2 oniguruma zlib];

    # Tests create Git repositories and check timed-out child processes with ps.
    nativeCheckInputs = [git unixtools.ps];

    meta = {
      description = "A code review TUI with vim keybindings";
      homepage = "https://github.com/${source.owner}/${source.repo}";
      license = lib.licenses.mit;
      mainProgram = "tuicr";
      platforms = lib.platforms.all;
    };
  }
