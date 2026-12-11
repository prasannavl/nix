# Stacked z → nix review

Author: pvl\
Owner: @pvl

Review the frozen z source series against nix, port coherent shared units, and
measure compatibility without importing z's repository identity or private
policy. See [live work and gates](TODO.md) and [review history](HISTORY.md).

## Contract

- The frozen review covered 227 z commits directly, without subagents: nine
  batches of 25, then two commits. Review progression did not require separate
  approval for each batch; code-bearing integration did.
- Within that series, standing approval covered signed integration and verified
  worktree retirement for batches whose entire own delta was in `.agents/`,
  including batch 10. It never approved held code ancestors. Apply only the
  approved documentation delta when checkpoint ancestry contains held code.
- The series used separate signed `checkpoint/z-to-nix-NN` branches for
  predecessor logical commits. Keep recovery refs. Do not clear or commit an
  unapproved review worktree's visible delta to make a successor base.
- Further code-bearing integration requires separate user approval. Moving main
  does not update other HEADs/indexes; re-anchoring must preserve each staged
  delta and intervening user work. Never copy an older cumulative tree over
  main. Disjoint approved documentation receipts may advance a review base by
  fast-forward only when its original staged delta remains byte-identical.
- This layout migration grants no new authority. No pushes, deployments, live
  probes, credential/profile activation, branch deletion or history rewrites.
- Preserve nix identity/MIT licensing, host/user policy, Dotlink and other local
  inputs, Rust composition/lock policy and identity-owned tests. No blanket tree
  replacement or revival of retired layouts/private products.
- Share complete implementation/test/caller units. Later source fixes may be
  used to keep a unit coherent; identify them in its ledger. Portable changes
  created during forward reconciliation remain explicit carry-forward units, not
  extra entries in the frozen source queue.
- Per-batch exact-path checks and scoped shared-tree audits do not certify
  blanket byte/type/mode/presence parity or operational readiness.

## Baselines

- Source window: `13dafcdedeb2362ae670b65437a5a26af677f75a` →
  `b1a0f5bb4f57e2a7c6ea2648deed412c42d33171` (227 commits).
- Source handoff at review start: z `8ad96801da28a8feaada5f2de3ce8191b1def099`.
- Initial target: nix `e74e990c65cd76b9b418a22c50a416a03e960bf1`; its Dotlink
  lock differs from old `ae477b88`. Before batch 01 integration, external main
  advanced to `91ad59db` with three Dotlink host changes. All are preserved.
- Batch 02 base: integrated main `472863a548f972f0e723a7e9049d340fb50a2cd3`.
- [Frozen complete-DAG queue](../../docs/notes/tooling/z-to-nix-2026-10/source-queue.tsv);
  SHA-256 `ff8e15891c1843ed851547b865ea8a6c4eaadf162892672617638c14d7bd05cc`.
  Reverse rows are 84–310. Merge deltas use first parents.

## Method

1. Review intent and every changed path; secret-bearing paths by filename only.
2. Record adopted, adapted, already adopted/superseded, or retained-policy
   dispositions and proof. Current source/tests outrank stale intermediate
   implementations. A missing path is not silently treated as shared equality.
3. Validate canonical format/lint, affected synthetic/package checks and exact
   touched-path types/modes. Preserve caller-owned default behavior.
4. Stage explicit paths for Git-aware validation; record HEAD, candidate tree
   and predecessor boundary. Leave each unapproved review delta staged. Create
   needed successor checkpoints separately in signed logical code/test/caller/
   docs units; verify exact final trees and retain checkpoint branches.
5. For approved integration, preserve actual main and independently advanced
   changes; verify signatures and exact candidate tree before clean-worktree
   removal. Start the next batch from the integrated or checkpoint tip. Preserve
   historical evidence, queues and all other worktrees.

## Evidence

- [Reverse commit/path ledgers](../../docs/notes/tooling/z-to-nix-2026-10/) and
  [checkpoint review protocol](../../docs/notes/tooling/z-to-nix-2026-10/checkpoint-review.md).
- [Follow-up port receipts](../../docs/notes/tooling/abird-port-2026-11-followup/README.md).
- Prior forward reports remain in z; no historical report/queue rewriting.
