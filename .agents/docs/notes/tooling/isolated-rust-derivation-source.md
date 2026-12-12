# Isolated Rust derivation source

- `pkgs/examples/hello-rust-isolated` uses an explicit `buildAttrs.src` fileset:
  `Cargo.toml`, `Cargo.lock`, `src/` and optional Cargo config. Keeping inputs
  inside these paths is intentional; add new inputs explicitly. Docs, evaluator
  tests, local build output and Cargo credentials are not build inputs.
- The original checkout still drives lock discovery and package operations. Keep
  the source basename for Crane's dummy source. The service rebinds via the
  original `default.nix`, not the Cargo fileset. On rustPlatform the existing
  lock installer can copy the same lock bytes for the filtered override; no lock
  or vendor policy changed.
- Adopt at the package boundary. Shared workspaces retain their existing source
  constructor; fetched sources and flake acquisition are unchanged.

## Evaluation-only regression

From the repository root with the locked Nixpkgs and Crane sources cached. The
probe imports only the package and core modules, not the root flake. No builds.

```bash
(
  set -eu
  project=pkgs/examples/hello-rust-isolated
  mkdir -p "$PWD/.cache"
  scratch=$(mktemp -d "$PWD/.cache/isolated-source.XXXXXX")
  cleanup() {
    case $scratch in
      "$PWD"/.cache/isolated-source.??????) rm -rf -- "$scratch" ;;
    esac
  }
  trap cleanup EXIT
  fixture="$scratch/$project"
  mkdir -p "$fixture/.cargo"
  cp -r "$project"/{default.nix,Cargo.toml,Cargo.lock,src} "$fixture/"
  printf '[build]\nincremental = false\n' > "$fixture/.cargo/config.toml"
  probe() {
    LANE1_PROJECT_ROOT="$scratch" nix eval --offline --impure \
      --option allow-import-from-derivation false --json \
      --expr "import ./$project/tests/source.nix {projectRoot = builtins.getEnv \"LANE1_PROJECT_ROOT\";}"
  }
  probe > "$scratch/clean.json"
  mkdir -p "$fixture/target/debug" "$fixture/docs" "$fixture/.cache"
  touch "$fixture"/{target/debug/marker,docs/notes.md,.cache/scratch,.cargo/credentials.toml}
  probe > "$scratch/dirty.json"
  cmp "$scratch/clean.json" "$scratch/dirty.json"
  printf '\n// input edit\n' >> "$fixture/src/main.rs"
  probe > "$scratch/edited.json"
  jq -e -s '.[0] as $a | .[1] as $b |
    all(["crane", "fallback"][]; . as $k |
      ($a[$k].build != $b[$k].build) and
      all($a[$k].checks | keys[]; . as $check |
        $a[$k].checks[$check] != $b[$k].checks[$check])
      and ($a[$k].vendor == $b[$k].vendor))
    and ($a.crane.deps == $b.crane.deps) and ($a.crane.lock == $b.crane.lock)' \
    "$scratch/dirty.json" "$scratch/edited.json"
)
```

The probe checks exact source roots, stable identities after unrelated edits,
and invalidation for a Rust edit without changing dependency or vendor
identities. It does not qualify compiled output.
