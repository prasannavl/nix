# TODO spec normalization

`.agents/plans/README.md` is byte-identical across the ten repos in scope.
Repository-specific rules live in `AGENTS.md`. The index holds status and
priority; the plan TODO holds live work and verification. `HISTORY.md` is
optional. Retain old event files as linked historical records, not a second live
checklist.

- `z` grandfathers only already-active legacy plans. New and reopened plans
  follow the shared spec.
- Migrate `nix`'s legacy reverse-port plan before resuming it. Preserve plan
  IDs, owners and verification status during migration.
- ZeroGravity's former planning README preface is retained as a historical
  reference. Its root TODO continuation was not changed.
