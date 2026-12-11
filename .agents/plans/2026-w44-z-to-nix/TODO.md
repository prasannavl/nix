# 2026-w44-z-to-nix

Base: `e74e990c65cd76b9b418a22c50a416a03e960bf1`

[Scope and contract](README.md) · [History and raw events](HISTORY.md)

## Committed

### `472863a5` through `2c9e2b41` — frozen reverse review

Reviewed all 227 source commits and matched 7,474 first-parent events to the
ledgers. All ten batches landed and their review worktrees were retired
normally; signed checkpoint and recovery refs remain, including
`agent/z-to-nix-01` at `18239f4d`.
[Event 0027](events/0027-batches-08-10-integrated.md) supersedes earlier held
status: approval of 08–09 resolved the formatter prerequisite for docs-only
batch 10.

| Batch | Reverse rows | Frozen queue rows | Integrated tip |
| ----- | ------------ | ----------------- | -------------- |
| 01    | 1–25         | 84–108            | `472863a5`     |
| 02    | 26–50        | 109–133           | `86b05006`     |
| 03    | 51–75        | 134–158           | `d4c96718`     |
| 04    | 76–100       | 159–183           | `b8af31d6`     |
| 05    | 101–125      | 184–208           | `54f2ce63`     |
| 06    | 126–150      | 209–233           | `05b1e0c5`     |
| 07    | 151–175      | 234–258           | `3ee6f36f`     |
| 08    | 176–200      | 259–283           | `9df47137`     |
| 09    | 201–225      | 284–308           | `33ef9a45`     |
| 10    | 226–227      | 309–310           | `2c9e2b41`     |

### `40dac5f5f`, `0dabd48b8` — carry-back port and divergence triage

- [Event 0028](events/0028-forward-port-integrated.md): ported the shared
  portion of `070011e2..c735a7247` as seven signed units after `7723150f5`,
  through `12244f6d1`. The audit found `lib/` 548/563 and `pkgs/` 488/505 shared
  paths equal by bytes, type and mode. Follow-up triage classified the 67
  differences and ported the missing Access identity-provider secret-ref
  resolver plus local guidance corrections. See the
  [port and audit receipts](../../docs/notes/tooling/abird-port-2026-11-followup/README.md).

### `0d1d1ee66` — tail audit

- [Event 0029](events/0029-abird-tail-audit.md): `c735a7247..d968b3885` (9
  commits), no code to port; aligned one shared guidance file at `f5bfc5b1a`.
  Snapshot: `lib/` 547/561, `pkgs/` 486/503 and 1119/1185 common paths equal
  overall, with 38 differing shared files classified.

### `2f100c51c` — first tail port

- [Event 0030](events/0030-abird-tail-port.md): `d968b3885..f20876d35` (9
  commits), bundled Prisma migration for Excalidash, host-manager activation
  failure diagnostics and two documentation units. Snapshot: `lib/` 548/563,
  `pkgs/` 492/509 and 1125/1192 common paths equal overall.

### `c21c683be` — second tail port

- [Event 0031](events/0031-abird-tail-port-2.md): `f20876d35..46c3b6298` (5
  commits), NVIDIA driver branch tracking, exact Go toolchains for Tailscale
  with `go-overlay`, and toolchain cache trust; two host-local pin commits
  skipped. Snapshot: `lib/` 546/561, `pkgs/` 492/509 and 1123/1190 common paths
  equal overall; the 67 differing files were the same classified set as 0030.

## Uncommitted

- [ ] Final global byte/type/mode/presence compatibility remains uncertified.
      The completed carry-back and tail audits are scoped snapshots, not blanket
      parity or proof that each historical carry-back item landed in both trees.
      See the
      [batch 10 carry-back list](../../docs/notes/tooling/z-to-nix-2026-10/batch-10.md)
      and [batch 09 fixture notes](events/0024-batch-09-reviewed.md). No private
      parity certification or compatibility-binary cutover.
- [!] Keep z's final unstable/Tailscale update deferred in its tracked unapplied
  patch. No nix Tailscale downgrade or restart-policy change; the exact Go
  toolchain port did not lift this hold.
- [!] Incus downgrade/rollback safety is unverified and remains an independent
  deployment blocker. Deployment and live acceptance are not authorized.

## Tests and verification

- [x] Actual-main canonical format/lint, 15 focused check realizations and 179
      all-system no-build/no-IFD checks (90 x86 Linux, 89 ARM Linux) passed at
      `2c9e2b41`. Existing outputs may have been reused; not a fresh build or VM
      pass. See [0027](events/0027-batches-08-10-integrated.md).
- [x] `nix run .#lint` (diff scope, seven host `drvPath` evaluations), targeted
      format checks and focused Cloudflare/AI checks passed for the seven-unit
      port; Stalwart `drvPath` evaluated, not built. See
      [0028](events/0028-forward-port-integrated.md) and the
      [verification receipt](../../docs/notes/tooling/abird-port-2026-11-followup/verification.md).
- [x] `nix fmt` and `nix run .#lint -- --diff --base HEAD` passed for the
      documentation-only [0029 audit](events/0029-abird-tail-audit.md) and the
      [0030 port](events/0030-abird-tail-port.md). Excalidash helper suite 9/9
      and `cargo test -p abird-host-manager` passed for 0030; an intermittent
      descriptor test failure also reproduced on unchanged upstream bytes.
- [x] Format/diff lint, two host `drvPath` evaluations, `lib-nix-repo-registry`
      and updater suite (153/153) passed for
      [0031](events/0031-abird-tail-port-2.md); package version resolution only,
      no host build or live operation.
- [ ] Full-lint, whole-system/image builds, fresh VM/runtime, rollback and live
      deployment qualification are not established by these port receipts.
