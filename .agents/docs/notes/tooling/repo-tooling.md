# Repo Tooling

## Scope

Canonical tooling rules for Bash entrypoints, lint and fmt orchestration,
package-local verification, human docs maintenance, and small shared maintenance
scripts.

## Bash entrypoint rules

- Repo Bash entrypoints should use:
  - `#!/usr/bin/env bash`
  - `set -Eeuo pipefail`
- Keep executable flow inside functions.
- Initialize shared runtime state in `init_vars`.
- Own runtime-shell setup inside `ensure_runtime_shell`.
- Thin wrappers may skip their own runtime-shell bootstrap only when the
  delegated entrypoint already owns that responsibility.
- Grouped `local` declarations are allowed when readability stays clear.

## Lint and fmt contract

- `nix run .#lint` is the canonical lint entrypoint.
- Plain lint must stay read-only and CI-safe.
- Fix behavior remains explicit under `nix run .#lint -- fix`.
- `nix fmt` and the repo formatter should own Markdown formatting through
  `deno fmt`; line-length lint should not fight the formatter.
- Respect real CLI limits for wrapped tools such as `statix fix`.
- Keep `nix flake check --no-build` in the baseline lint path.
- Pre-push diff-scoped lint is the preferred local Git hook. The hook should
  cover the pushed range in one run rather than gating every commit.

## Package-local verification

- Root tooling owns files outside `pkgs/`.
- Child flakes under `pkgs/` own their language-specific checks and fix flows
  through the shared package contract.
- Shared helper libraries should own language conventions end to end where
  practical so child flakes do not repeat boilerplate.
- Diff lint selects a package for changes under its directory or matching
  `passthru.pkgOps.watchPaths`. List literal repo-relative files or directories,
  not globs. Spaces work; avoid tabs, line breaks and backslashes in manifest
  paths (lint reads TSV). Tracked deletions relative to the diff base select
  packages too; file linters still receive only existing paths. Watches are
  selection metadata, not build inputs. With a clean worktree and `--base HEAD`,
  both file and package selection use `HEAD^` if available. Dirty worktrees do
  not use that fallback.
- For a test that needs a host runtime, set
  `passthru.pkgOps.checks.test.command` to a command run from the package
  directory. Use `runtimeInputs = []` if the command checks its own
  prerequisites. Selected diff, `--project` and `--full` lint run it;
  `--full-no-test` skips it. This alone does not register a flake check or a
  host build dependency.

## Human docs and commands

- Human-facing docs should front-load purpose, commands, key rules, and
  declaration shapes.
- Prefer short root-exported commands such as `nix run .#lint` and
  `nix build .#<name>` when the root export exists.
- Keep package-local commands only where the package intentionally exposes a
  non-root workflow.
- `README.md` should carry a concise contributing section that points at the
  canonical formatter, lint entrypoint, and hook installer.

## Small maintenance conventions

- Commits and tags are SSH-signed (`commit.gpgsign=true`, `gpg.format=ssh`).
  Non-interactive agent shells may lack the desktop `SSH_AUTH_SOCK`, so
  `git commit` fails with `Couldn't get agent socket?`. Export
  `SSH_AUTH_SOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gcr/ssh"` before
  committing or pushing, then confirm with
  `git cat-file commit HEAD | grep -m1 gpgsig`. See
  `.agents/docs/notes/hosts/pvl-a1-sway-ssh-agent-2026-04.md`.
- `scripts/update.sh --only-flake` is the repo-wide flake-lock updater. It
  updates the root lock, delegates declared child URL synchronization to
  `scripts/update/helper.py child-refs --write`, then refreshes existing child
  locks. The same support helper owns read-only external-source reporting
  through `report-sources`; subcommands keep lookup and mutation behavior
  separate. Child-lock discovery is `flake-dirs`, which prunes Git-ignored trees
  such as `tmp/` and `worktrees/` so scratch or vendored flakes never reach
  `nix flake update`. Focused offline ref validation uses `child-refs --check`.
- VS Code packaging and update automation should stay explicit about upstream
  source, pinned hashes, and toolchain dependencies needed by the configured
  extensions.
- External package discovery is convention-based: `sources.nix` enables
  reporting, while an adjacent executable `update.sh` additionally enables
  updates. `scripts/update.sh` scans both `lib/ext` and `pkgs/ext`.
- Podman Compose image maintenance uses one provenance-aware tool for read-only
  reports and atomic declarative updates. `--only-images` updates fixed image
  tags; combine it with `--report` for the read-only view. For shared manifests,
  see
  [updating image pins](../../../../docs/podman-compose.md#updating-image-pins).
- Exact image-declaration matching must compare the complete declaration token,
  not a raw substring. Pins such as `ollama:0.34.0` and `ollama:0.34.0-rocm` may
  coexist in one owning file; treating the former as a match inside the latter
  creates overlapping edits that the atomic writer must reject. Keep that
  rejection as the final safety boundary and cover prefix-tag pairs in matcher
  regression tests.

## Source of truth files

- `.agents/docs/lang-patterns/bash.md`
- `.agents/docs/lang-patterns/markdown.md`
- `scripts/lint.sh`
- `scripts/fmt.sh`
- `scripts/git-install-hooks.sh`
- `scripts/update.sh`
- `scripts/update/helper.py`
- `scripts/update/podman-images.py`
- `ab/repo/tasks.nix`
- `ab/core/packaging/pkg-helper.nix`
- `README.md`

## Provenance

- This note replaces the earlier dated Bash, lint, helper, docs-maintenance,
  package-contract, and small-tooling notes from March and April 2026.
