# AGENTS.md

<!-- BEGIN common -->

## Common

### Shared conventions

- **Source of truth.** Live source, tests and executed results outrank dated
  prose. Follow the repository's planning entry point where it has one.
- **Simple, reusable primitives.** Keep primitives small, clear, and composable.
  Put each in the layer that owns it and reuse it across libraries and
  consumers. Prefer direct APIs and abstractions that add no runtime cost where
  practical. Avoid parallel implementations; generalize when it simplifies the
  design or gives a likely extension a clean path without adding needless
  complexity.
- **Performance without maintenance debt.** Favor a simple, intuitive
  high-performance design when one exists. Take easy wins in allocations,
  copies, or dispatch where they matter. Otherwise choose the simplest correct
  design and optimize measured hot paths without making the rest harder to
  maintain.
- **Batch checks for substantial changes.** Assemble related changes, including
  parallel contributions, before running the combined gates. Use a small set of
  meaningful behavior, numerical, and lifetime regressions as applicable; reuse
  existing tests and fixtures. Run narrow checks during implementation for
  concrete blockers or risks, not a separate build, test, review, evidence, or
  acceptance cycle for every binding, reader, helper, layer, or commit. After
  fixes, rerun affected coverage; repeat broad checks when the change or a
  required gate calls for it.
- **Don’t overengineer tests, checks, pins, or evidence.** Prefer simple, direct
  tests that exercise real behavior. Reuse existing end-to-end checks, fixtures,
  and results where they still apply. Add coverage for a concrete bug, changed
  behavior, or uncovered contract; don’t build new harnesses, fixture matrices,
  or per-helper proofs unless simpler checks can’t cover a real gap. Record what
  ran, what passed, and what remains unverified. Don’t create snapshots, hashes,
  pins, or receipts just to document progress; pin exact identities when
  correctness, reproducibility, or a fair comparison depends on them.
- **XDG paths.** Where the project owns user config, data, cache or state,
  resolve it under `$XDG_*_HOME/abird/<project>` — an absolute XDG base, falling
  back to `HOME` when unset. No legacy or alternate root.
- **Shared `.gitignore`.** Keep shared blocks mechanical; place repo-specific
  entries after them.
- **Preserve other work.** Never revert or overwrite changes you did not make.
- **Owned changes only.** Commit only the paths you changed for the request.
  Before committing, inspect `git diff --cached --stat`; if it lists files you
  did not touch, stop and ask — unless the user explicitly asked you to include
  them.
- **Ownership.** Do not edit another owner's plan or worktree unless the user
  explicitly asks. Follow the repository's rules for reconciling shared plans.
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

### Worktrees and scratch

- Add a linked worktree only when isolation is needed and repository rules allow
  it.
- Scratch: gitignored `.cache/` in either checkout; a short real temp path only
  when required. Budget 100 GB per repo across checkouts, check host headroom,
  and measure by free-space delta (`du` overcounts shared extents).
- Own your space: keep needed results, clear disposable scratch at closeout even
  below budget, and when retiring a handed-off worktree with no unique work
  delete its dedicated scratch/build tree under repo rules. Keep the primary
  checkout's normal build outputs.
- Any agent may delete a whole named `.cache/` tree idle >7 days after verifying
  path and inactivity (mtime alone isn't proof); never prune single files or
  `.cache/` itself, and leave active, retained or project-managed state. If
  nothing is safe, stop adding scratch and report it.

### Common language and tooling

#### Store hygiene (Nix)

- Refs: use `.#attr`, `/abs/repo#attr`, `git+file:///abs/repo` (pin `rev` for
  exact snapshots) or the flake's `self`. Never pass a live checkout to
  `builtins.getFlake` (`"/abs/repo"`, `"path:/abs/repo"`, `(toString ./.)`) or
  use CLI `path:` on one: the path fetcher copies the entire tree, including
  ignored files and generated output, even offline or in a dry run. Use `path:`
  only for prepared inputs and `--no-link` when nothing is retained. No result
  links inside build or cache directories: they pin store paths.

#### Rust

- Prefer direct, composable APIs. Borrow data when callers need not take
  ownership, reuse existing Rust types when they fit, and favor static dispatch
  and zero-cost abstractions where they keep the design clear. Avoid needless
  indirection and allocations.

When working on a repo-owned Cargo project:

- Primary checkout: plain `cargo` into its normal `target/`, kept warm. Never
  set `CARGO_TARGET_DIR` or any build-dir override there.
- Linked worktree only: an absolute
  `CARGO_TARGET_DIR=<primary>/.cache/build/<worktree-id>/` — under the primary
  checkout, never the worktree, so seeding reflinks against `<primary>/target`
  (same filesystem) and the repo keeps one `.cache` to inspect and prune; a
  relative value would resolve against the CWD. Use repo-specified tooling where
  it exists; never share `CARGO_BUILD_BUILD_DIR`. Maximize reuse, don't skip:
  seed the non-workspace (registry) `deps/`, `.fingerprint/` and `build/`
  entries from the primary `target/` with `cp --reflink=always -a` and preserved
  relative paths. Cargo matches per unit, so identical-input entries are Fresh
  and the rest rebuild — a different toolchain, profile, target triple or
  feature set only reduces reuse, so seed anyway; an rlib without its
  fingerprint is never Fresh, and `build/` outputs are what kache cannot cover.
  No reflink support → copy only within the 100 GB budget, or skip. Never seed
  workspace-crate fingerprints or `incremental/`, and never hardlink or clone
  the whole target. Verify reuse (`fresh:true` in
  `cargo build --message-format=json`); keep kache where configured and don't
  assume it is active in every shell or that a reflink hits.
- Never prune the primary `target/` to retire a worktree.

### Plans and parallel work

- Follow the [TODO spec](.agents/plans/README.md#todo-spec). Use
  `.agents/plans/TODO.md` for the index and `<plan>/TODO.md` for live work and
  verification. Only the coordinator reconciles shared plan state.

### Agent material

- Keep current repo-wide architecture, design, UX, contracts and runbooks in
  `.agents/docs/`. Keep useful working notes in `.agents/docs/notes/`, organized
  by subject or owner; promote durable conclusions into the owning doc.
- Keep plan-specific design, research and verification with the plan in
  `.agents/plans/`. Use `.agents/runs/` for scratch and coordination and
  `.agents/skills/` for reusable agent instructions. Create optional directories
  only when needed; do not sweep runs or skills into the archive.

### Archive consolidation

- `.agents/archive/` is the only archive root. Keep the archive tracked in Git.
  Consolidate only on explicit user request, not at closeout or on a schedule.
  Keep legacy paths readable until an authorized migration; do not add other
  archive roots.
- Verify the actual checklist, required gates and owning design before moving a
  plan. A Closed label or an accepted checkpoint is not proof of full
  completion. Do not archive an incomplete, blocked or paused plan without
  explicit user authorization for that plan. Keep current guidance and evidence
  with its owner. Archive a completed checkpoint or superseded snapshot from
  unfinished work only when the remaining scope stays visible with the live
  owner.
- Use `.agents/archive/<year>-q<n>/{plans,docs,notes}/` (e.g. `2026-q4`). File
  by plan closure, document supersession or the events a note records, not by
  the move date. Create only populated buckets: `plans/` for plan records and
  standalone checkpoints, `docs/` for superseded standalone docs, and `notes/`
  for retired notes and handoffs.
- Preserve stable plan IDs, multi-file plan directories, provenance and exact
  verification. Update Closed index links and other references in the same
  change. When reopening an archived plan, restore it to the live layout and
  repair references.

<!-- END common -->

<!-- BEGIN repo-specific -->

## Repository

Open-source (MIT); the `nix` lineage.

<!-- BEGIN monorepo -->

### Planning and docs

- Keep existing plan IDs stable.
- **Docs.** Before loading context, list `.agents/docs/` 2-3 levels deep as
  needed and read the relevant subtree; there is no docs index file to maintain.
- Record reusable, user-approved processes in `.agents/docs/playbooks/` and
  task-specific memory in `.agents/docs/notes/`; keep notes scoped to one task.
- Treat `.agents/docs` updates as a closeout gate for non-trivial work.
- Use `.agents/runs/<session>/` for coordination and `.agents/runs/locks` for
  cross-agent locks. Use `worktrees/<session>` when isolation is needed; clean
  up on success.

### Safety

- **Master pushes.** Never push `master`/`main` on your own initiative — not
  after commit, merge, rebase, cherry-pick, worktree sync, or task completion.
  Commit freely on your own branch; pushing any set to master is a handoff
  awaiting human review of that set. Fresh, explicit approval each time; earlier
  or blanket approval does not carry over.
- This monorepo requires an explicit instruction before any commit or push, not
  only before destructive operations.
- Do not use `path:` flake refs for validation or builds. From the repo root use
  `.`; from outside use the absolute repo path; for committed snapshots use
  `git+file://`. CLI only — a filesystem path is never safe in
  `builtins.getFlake` (see Store hygiene).
- Never read `data/secrets/**/*.key` (or equivalent). You may list filenames,
  but never read their contents, directly or indirectly.
- Do not commit `.terraform/`, `*.tfstate` or `*.tfstate.*`.

### Repository language and tooling

- Scan `.agents/docs/lang-patterns/<language>.md` before editing a language, and
  `.agents/docs/design-patterns/` for architecture rules.
- For Rust packages under `pkgs/`, follow the workspace and packaging rules in
  [.agents/docs/lang-patterns/rust.md](.agents/docs/lang-patterns/rust.md).
- For Node, Bun and other packages, follow the owning package's pinned tools and
  the
  [language packaging rules](.agents/docs/design-patterns/language-packaging.md).

#### Gates

`nix fmt` and `nix run .#lint`; the `pre-push` hook runs the diff-based lint,
and `nix flake check` runs the full reproducible build and lint.

<!-- END monorepo -->

<!-- END repo-specific -->
