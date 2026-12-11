# Agent archive consolidation — 2026-12-11

- Moved 416 records to `.agents/archive/2026-q{2,3,4}/`, including the
  [Rust foundation capsule](../../../plans/2026-w40-rust-fabric-implementation/README.md)
  whose manager checkpoint landed at `a63ce442d` on 2026-10-13. The optional
  byte-determinism failure and the separate broad-adoption boundary are not
  passes.
- The Rust evidence symlink still points to the exact public store object. An
  indirect GC root was registered and verified at the new path before removing
  the old rooted link. No build or substitute was needed.
- The [reverse-port plan](../../../plans/2026-w44-z-to-nix/README.md), its queue
  link and its work log stayed live and byte-identical during consolidation; see
  the separate layout migration below.
- Verified relocated evidence bytes, navigation targets, the repository index,
  and both layers of `flake.lock`. Historical path literals in evidence refer to
  the checkout at `c90c9a76f`. No product tests, commit or push in this pass.

## Completion re-audit

The Rust foundation manager checkpoint is accepted, but the original
package-wide, cost and platform gates were not fully established. Restored the
whole plan and its evidence to
[live Icebox ownership](../../../plans/2026-w40-rust-fabric-implementation/TODO.md);
re-rooted the evidence at the live location. No build or adoption was resumed.

## Residual reverse-port layout

Migrated only `2026-w44-z-to-nix` to the live plan layout. It remains active P2
under `@pvl`. The [TODO](../../../plans/2026-w44-z-to-nix/TODO.md) preserves
carry-back results and open gates; the
[history](../../../plans/2026-w44-z-to-nix/HISTORY.md) links all 31 raw events.
Removed the queue symlink and the now-empty legacy `work/` and `queue/`
directories. Verified event SHA-256s against the original Git paths, local
links, the Git index and both layers of `flake.lock`. Scoped Deno format and
Markdownlint passed; no repo-wide or product checks. No archive, new authority
or port work.
