# AGENTS.md

<!-- BEGIN common -->

## Shared conventions

These are byte-identical across all abird repositories. Repo-specific rules
follow the markers below.

- **Source of truth.** Live source, tests and executed results outrank dated
  prose. Start at `.agents/plans/README.md` (overview + spec), then work from
  `.agents/plans/TODO.md` (the queue).
- **XDG paths.** Where the project owns user config, data, cache or state,
  resolve it under `$XDG_*_HOME/abird/<project>` — an absolute XDG base, falling
  back to `HOME` when unset. No legacy or alternate root.
- **Shared `.gitignore`.** The block at the top of `.gitignore` is identical
  across repos; repo-specific entries follow it. Keep it mechanical.
- **Preserve other work.** Never revert or overwrite changes you did not make.
- **Owned changes only.** Commit only the paths you changed for the request.
  Before committing, inspect `git diff --cached --stat`; if it lists files you
  did not touch, stop and ask — unless the user explicitly asked you to include
  them.
- **Ownership.** A plan directory belongs to the `@owner` on the queue line, and
  the coordinator alone reconciles `.agents/plans/TODO.md`; do not edit another
  owner's plan or worktree unless the user explicitly asks.
- **Clean pushes.** Do not push from a dirty worktree unless the user explicitly
  asked to include those changes; otherwise commit/stash your own change first,
  or push from a clean temporary worktree.
- **Terse writing.** Keep code comments and docs succinct. Comments need not be
  full sentences; prefer symbols and fragments unless the user asked for an
  explanation or the topic is design-level or otherwise complex. Prefer bullets
  and engineering focus over prose in other docs.
- **Terse output.** Keep replies short and on point, preferably bulleted; avoid
  prose unless the user asked for an explanation. Be terse without dropping
  detail.
- **Git safety.** Commits are signed; never disable signing. Never push,
  force-push, tag, publish, deploy, or run destructive operations — history
  rewrite, `reset --hard`, branch deletion, or touching another agent's staged
  or uncommitted work — without explicit user confirmation for each action. A
  request to "commit" or "apply" is not authorization to push.
- **Master pushes.** Never push `master`/`main` on your own initiative — not
  after commit, merge, rebase, cherry-pick, worktree sync, or task completion.
  Commit freely on your own branch; pushing any set to master is a handoff
  awaiting human review of that set. Fresh, explicit approval each time; earlier
  or blanket approval does not carry over.

## Store hygiene (Nix)

- Never pass a filesystem path to `builtins.getFlake` (`"/abs/repo"`,
  `"path:/abs/repo"`, `(toString ./.)`): it uses the path fetcher, copying the
  whole worktree (`.git/`, `target/`, ignored files) into the store per call.
  Since content changes, every call re-hashes — no dedup, cache or reuse — and
  copies persist until manual GC (measured 13-86 GiB/call, ~200 GiB/day in
  per-host eval loops). Use `"git+file:///abs/repo"` (tracked only, stable hash)
  or the flake's `self`; keep build output out of the tree (`CARGO_TARGET_DIR`).
  CLI refs (`nix build .`, `/abs/repo`, `nix flake metadata <path>`) are safe:
  they detect the git tree.
- Never leave `target/<name> -> /nix/store/...` symlinks: indirect GC roots that
  pin store paths forever; `du` and mtime cleanup never reclaim them.

<!-- END common -->

<!-- BEGIN monorepo -->

## Plans and parallel work

- Durable plan: `.agents/plans/<plan-id>.md`. Priority: the
  `.agents/plans/queue/p<priority>-<plan-id>.md` symlink (P2 normal; P0 needs
  explicit human promotion and a named incident coordinator). Live state:
  `.agents/plans/work/<plan-id>/README.md` with append-only `events/` as the
  authoritative record. Closeout moves to `.agents/plans/archive/` and
  `.agents/plans/done/`, removes the queue symlink and keeps the raw events.
- Plan IDs use `<creation-year>-w<creation-iso-week>-<kebab-name>` and stay
  stable across queue moves, work, closeout, archival and reopening.
- Start at `.agents/plans/README.md` (overview + spec) and work from
  `.agents/plans/TODO.md` (the queue).
- **Docs.** Before loading context, list `.agents/docs/` 2-3 levels deep as
  needed and read the relevant subtree; there is no docs index file to maintain.
- Scan `.agents/docs/lang-patterns/<language>.md` before editing a language, and
  `.agents/docs/design-patterns/` for architecture rules.
- Record reusable, user-approved processes in `.agents/docs/playbooks/` and
  task-specific memory in `.agents/docs/notes/`; keep notes scoped to one task.
- Treat `.agents/docs` updates as a closeout gate for non-trivial work.
- Use `.agents/runs/<session>/` for temporary parallel work (and
  `.agents/runs/locks` for cross-agent locks); use `worktrees/<session>` for
  multi-file edits; clean up on success.
- Keep temporary files in `tmp/` at the repo root and clean them up, or ask
  before keeping them for debugging.

## Safety

- This monorepo requires an explicit instruction before any commit or push, not
  only before destructive operations.
- Do not use `path:` flake refs for validation or builds. From the repo root use
  `.`; from outside use the absolute repo path; for committed snapshots use
  `git+file://`. CLI only — a filesystem path is never safe in
  `builtins.getFlake` (see Store hygiene).
- Never read `data/secrets/**/*.key` (or equivalent). You may list filenames,
  but never read their contents, directly or indirectly.
- Do not commit `.terraform/`, `*.tfstate` or `*.tfstate.*`.

## Gates

`nix fmt` and `nix run .#lint`; the `pre-push` hook runs the diff-based lint,
and `nix flake check` runs the full reproducible build and lint.

<!-- END monorepo -->

<!-- BEGIN repo-specific -->

## Repository

Open-source (MIT); the `nix` lineage.

<!-- END repo-specific -->
