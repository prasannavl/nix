# 2026-w44-z-to-nix history

[Plan](README.md) · [Live status and verification](TODO.md)

The events below are the byte-identical legacy records, in their original order.
Prior holds, validation boundaries and approvals are historical, not
instructions to resume. The review worktrees were under
`/home/pvl/src/nix/worktrees/z-to-nix-NN`.

## Frozen reverse review

- [0001 — authorization](events/0001-authorized.md)
- [0002 — batch 01 reviewed](events/0002-batch-01-reviewed.md)
- [0003 — staged review pause](events/0003-staged-review-pause.md)
- [0004 — batch 01 integrated](events/0004-batch-01-integrated.md)
- [0005 — checkpoint review contract](events/0005-checkpoint-review-contract.md)
- [0006 — batch 02 integrated](events/0006-batch-02-integrated.md)
- [0007 — batch 03 reviewed](events/0007-batch-03-reviewed.md)
- [0008 — batch 03 checkpoint](events/0008-batch-03-checkpoint.md)
- [0009 — batch 03 integrated](events/0009-batch-03-integrated.md)
- [0010 — batch 04 reviewed](events/0010-batch-04-reviewed.md)
- [0011 — batch 04 checkpoint](events/0011-batch-04-checkpoint.md)
- [0012 — batch 05 reviewed](events/0012-batch-05-reviewed.md)
- [0013 — batch 05 checkpoint](events/0013-batch-05-checkpoint.md)
- [0014 — batch 06 reviewed](events/0014-batch-06-reviewed.md)
- [0015 — batch 06 checkpoint](events/0015-batch-06-checkpoint.md)
- [0016 — batch 07 reviewed](events/0016-batch-07-reviewed.md)
- [0017 — batch 07 checkpoint](events/0017-batch-07-checkpoint.md)
- [0018 — batches 04–07 integrated](events/0018-batches-04-07-integrated.md)
- [0019 — Git-aware evaluation correction](events/0019-git-aware-evaluation-correction.md)
- [0020 — batch 08 reviewed](events/0020-batch-08-reviewed.md)
- [0021 — event-format policy correction](events/0021-event-format-policy-correction.md)
- [0022 — batch 08 checkpoint](events/0022-batch-08-checkpoint.md)
- [0023 — batch 09 shared unit](events/0023-batch-09-shared-unit.md)
- [0024 — batch 09 reviewed](events/0024-batch-09-reviewed.md)
- [0025 — batch 09 checkpoint](events/0025-batch-09-checkpoint.md)
- [0026 — batch 10 reviewed](events/0026-batch-10-reviewed.md)
- [0027 — batches 08–10 integrated](events/0027-batches-08-10-integrated.md)

The
[staged-review record](../../docs/notes/tooling/z-to-nix-2026-10/staged-review.md)
and the
[checkpoint report](../../docs/notes/tooling/z-to-nix-2026-10/checkpoint-review.md)
describe earlier states. 0027 records approved integration and retirement of the
last review worktrees; 0028 records the subsequent carry-back.

## Carry-back and later source tails

- [0028 — forward port integrated and audited](events/0028-forward-port-integrated.md)
- [0029 — Abird tail audit](events/0029-abird-tail-audit.md)
- [0030 — Abird tail port](events/0030-abird-tail-port.md)
- [0031 — Abird tail port, second pass](events/0031-abird-tail-port-2.md)

The two legacy plan documents can still be read at their original Git paths:

```sh
git show c90c9a76f:.agents/plans/2026-w44-z-to-nix.md
git show c90c9a76f:.agents/plans/work/2026-w44-z-to-nix/README.md
```
