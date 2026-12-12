{
  pkgs,
  app,
}:
pkgs.runCommand "repo-update-runtime-test" {
  nativeBuildInputs = [app pkgs.gitMinimal pkgs.gnugrep];
} ''
  # The installed command must not need a checkout to display help.
  cd "$TMPDIR"
  update --help | grep -F 'Usage: update'
  if update --repo "$TMPDIR" --report --only-ext; then
    echo "Accepted a Git-less repository" >&2
    exit 1
  fi

  # Resolve the target repository, not the executable's immutable store path.
  git init -q fixture
  cd fixture
  printf '%s\n' '{outputs = {...}: {};}' > flake.nix
  mkdir -p lib/ext pkgs/ext nested
  # No source units, no network, no lock updates.
  GITHUB_TOKEN= GH_TOKEN= update --repo "$PWD" --report --only-ext |
    grep -F 'No external source units selected.'
  (
    cd nested
    GITHUB_TOKEN= GH_TOKEN= update --report --only-ext |
      grep -F 'No external source units selected.'
  )
  test ! -e flake.lock
  touch "$out"
''
