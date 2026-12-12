# AI Nix Evaluation Source Refs (2026-05)

## Scope

This note applies to AI-agent validation commands in this repo: `nix eval`,
`nix run`, `nix build`, `nix flake check`, `nix flake show`, `nix develop`, and
`nix shell --inputs-from`.

## Rule

- Use explicit `path:` flake refs only for intentionally prepared inputs, never
  for a working checkout.
- Use Git-aware refs so Nix snapshots the tracked repo state and does not copy
  ignored or untracked build output such as `target/`, `node_modules/`,
  `.cache/`, or `.direnv/`.
- Source selection and lock writes are independent. Use `--no-write-lock-file`
  for read-only automation; use `--no-update-lock-file` when a release must fail
  rather than resolve a missing or stale lock. Keep lock updates explicit.
- From the repo root, prefer `.`:

  ```bash
  nix eval .#packages.x86_64-linux.example-hello-rust.src
  nix run .#lint
  nix build .#nixosConfigurations.pvl-x2.config.system.build.toplevel
  nix flake check --no-build .
  ```

- From outside the repo, use the absolute repo path without a `path:` prefix:

  ```bash
  nix run /home/pvl/src/nix#lint
  nix eval /home/pvl/src/nix#nixosConfigurations.pvl-x2.config.system.build.toplevel.outPath
  ```

- For an intentionally committed snapshot, use a Git flake ref:

  ```bash
  nix build 'git+file:///home/pvl/src/nix?rev=<commit>#<attr>'
  ```

## Disallowed forms

These command shapes copy ignored and untracked working-tree content into the
Nix store and can create very large `/nix/store/*-source` paths:

- `nix eval`, `nix run`, `nix build`, or `nix flake check` with an explicit
  path-scheme flake ref for the current directory, `$PWD`, or the repo root.
- `nix shell --inputs-from` with an explicit path-scheme flake ref.

## If untracked files are involved

If a validation appears to require untracked files, stop and make the state
explicit before evaluating. Prefer one of:

- use a Git-aware ref after the files are intentionally tracked;
- validate the specific file/module directly without converting the whole repo
  to a `path:` flake input;
- ask the user before using any command shape that would snapshot untracked or
  ignored content.

Do not use `path:` as a convenience shortcut during AI evaluation.

## Source ownership

- Inside a flake, reuse `self`. From a Nix expression outside the flake, use
  `ab.repo.flake.self {repoRoot = ...;}` for a checkout (including linked
  worktrees), or use `preparedSource` **instead** for an intentional Git-less
  export. The producer owns the export contents. There is no ignore-file
  fallback. Pass paths into shell-driven expressions as arguments, not Nix code.
- Unlike the CLI, `builtins.getFlake (toString ./.)` and an absolute path string
  passed to `builtins.getFlake` use the path fetcher. `--offline` and
  `--dry-run` do not prevent copying. Unit updaters use a checkout-only runtime
  shell.
- The installer validates what it ships. Both standard and custom images embed
  the exact snapshot used for target evaluation at `/etc/nixos`. A forbidden
  name fails evaluation; validation cannot undo a prior acquisition. The CLI
  accepts either `INSTALLER_REPO_ROOT` or `INSTALLER_PREPARED_SOURCE`. It does
  not write lockfiles; specs, stores and result links stay outside a prepared
  export. The offline installer may reopen that prepared tree as
  `path:/etc/nixos`.
- Reopening a prepared snapshot preserves source bytes, not Git revision
  metadata.
- Packages and checks select their own build inputs. See the
  [isolated Rust example](isolated-rust-derivation-source.md).

Offline regression tests (no system build or disk writes):

```bash
python3 -B ab/repo/tests/test_self_flake.py
python3 -B lib/tests/repository/pvl/test_installer_source.py
```
