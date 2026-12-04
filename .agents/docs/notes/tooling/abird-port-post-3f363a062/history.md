# Abird → PVL: history before the December 3 port

The previous port started on **PVL `016e4679c`**, reviewed **Abird through
`3f363a062`**, and landed its receipt in **PVL `5f55383a4`**. Today's receiver
base is **PVL `38e143c37`**. When Abird later took a change from PVL, only the
changes Abird made during that port are candidates to bring back.

## Original source ledgers through `3f363a062`

Each link opens the **per-commit dispositions at the PVL commit that recorded
them**, not a moving branch, a parity summary, or a new classification. `A..B`
means commits reachable from `B` but not `A`, including side parents. The row
numbers are those of the original receipts.

|           Historical source rows | Exact Abird range      | Original PVL ledger                                                                                                                                                                                       |  Clean | Adopted | Skipped |
| -------------------------------: | ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -----: | ------: | ------: |
|                            1–174 | `46c3b6298..39c711a7a` | [174 entries, including both merges](https://github.com/prasannavl/nix/blob/65e7f420affe29b61cf9d17d74afc8dddbb23027/.agents/docs/notes/tooling/abird-port-2026-11-25/commits.md)                         |     13 |      24 |     137 |
|                          175–221 | `39c711a7a..12fb4d8cd` | [47 entries, including the two original website commits](https://github.com/prasannavl/nix/blob/e3734fd70712716b985429fdd489a55c7623ac71/.agents/docs/notes/tooling/abird-port-post-39c711a7a/commits.md) |     11 |       8 |      28 |
|                          222–288 | `12fb4d8cd..3f363a062` | [67 entries, beginning with the rewritten websites](https://github.com/prasannavl/nix/blob/5f55383a4a8152cc0ed2611e0e775c2928573070/.agents/docs/notes/tooling/abird-port-post-12fb4d8cd/commits.md)      |      9 |       7 |      51 |
| **288 distinct historical SHAs** |                        |                                                                                                                                                                                                           | **33** |  **39** | **216** |

The
[previous receipt](https://github.com/prasannavl/nix/blob/5f55383a4a8152cc0ed2611e0e775c2928573070/.agents/docs/notes/tooling/abird-port-post-12fb4d8cd/README.md)
distinguishes the **4 already present** and **12 needing work** among its 16
applicable source commits. Its test-constructor work also completed older row
95; do not count that SHA twice. Its receiver history ends at `016e4679c`,
immediately before the receiver rows below.

**Why 288 rows but 286 reachable commits?** `39c711a7a` is an ancestor of both
later cutoffs. `12fb4d8cd` is **not** an ancestor of `3f363a062`: their merge
base is `4b642fc06`. Follow either pair from that fork:

| Site    | Original (no longer reachable at the cutoff) | Replacement (reachable) | Decision                                                                   |
| ------- | -------------------------------------------- | ----------------------- | -------------------------------------------------------------------------- |
| HiState | row 220 `81948d9b0`                          | row 222 `1ab0e5334`     | Skipped in both ledgers: product site, not a change to the shared builder. |
| Abird   | row 221 `12fb4d8cd`                          | row 223 `8f9604ecf`     | Skipped in both: product site and registration.                            |

Both replacements have different trees from their originals.
`12fb4d8cd...3f363a062` has **2 left-only / 67 right-only**. Thus
`174 + 47 + 67 = 288` original decisions, but `174 + (47 − 2) + 67 = 286` on
`46c3b6298..3f363a062`. Do not renumber the old rows or subtract the
replacements as well. `3f363a062` **is** an ancestor of today's frozen Abird tip
`b6f131cf0`: its 132 new commits give **420 receipt rows / 418 reachable** since
`46c3b6298`. Those 132 have their own ledger, not a second listing here.

### Earlier November cutoffs

For provenance before row 1, these consecutive ranges end at the excluded lower
bound `46c3b6298`. None is included in the 288:

- `13dafcded..070011e29`:
  [452 individual entries](https://github.com/prasannavl/nix/blob/02f40ac20d435460fd5b4c7b360eee3cbb9bd8c9/.agents/docs/notes/tooling/abird-port-2026-11/commit-ledger.md),
  including the 227 through `b1a0f5bb4` and the 225 after it.
- `070011e29..c735a7247`:
  [64 individual entries](https://github.com/prasannavl/nix/blob/40dac5f5fd3fd751855786caa27ec79f12c0d00c/.agents/docs/notes/tooling/abird-port-2026-11-followup/commits.tsv).
- `c735a7247..d968b3885`:
  [9 individual entries](https://github.com/prasannavl/nix/blob/0d1d1ee665d66e2c2c71e14d6abb908f6e6435e9/.agents/docs/notes/tooling/abird-port-2026-11-followup/tail-audit-2026-11-16.md#per-commit-disposition).
- `d968b3885..f20876d35`:
  [9 individual entries](https://github.com/prasannavl/nix/blob/2f100c51c80c8f70ddbdbad8d515ee92f90afebc/.agents/docs/notes/tooling/abird-port-2026-11-followup/tail-port-2026-11-17.md#commits).
- `f20876d35..46c3b6298`:
  [5 individual entries](https://github.com/prasannavl/nix/blob/c21c683be97311d976c5922aca001371c410f40f/.agents/docs/notes/tooling/abird-port-2026-11-followup/tail-port-2026-11-17b.md#commits).

## Receiver ledger: `016e4679c..38e143c37`

All **29 PVL commits**, oldest first, on a single parent chain. The excluded
base `016e4679c` fixed PVL's Prism listener/port mapping; it is not one of
the 29. The row numbers below cross-reference **15–43 in Abird's
[original PVL → Abird ledger](https://github.com/abird-ai/z/blob/b6f131cf084e46991e543d12e7a8e08181981f40/.agents/docs/notes/tooling/pvl-forward-2026-12-03/commits.md)**
(`831313cfc..38e143c37`). That ledger reports what Abird did with PVL commits.
The last column here answers the opposite question: what, if anything, comes
back to PVL?

### Previous port session: seven logical commits and its receipt

| Reverse row | PVL SHA     | Scope and provenance                                                                                                                                                                                                | Disposition for today's forward port                                                                                       |
| ----------: | ----------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
|          15 | `c7d8c9f22` | Rust timing guidance from `3ad5af88e`, `271d9798c`, `d81bdc30f`: observe progress, derive timeouts from operation budgets, release gates on drop and assert the intended outcome.                                   | Already integrated. Keep PVL examples; do not import controller fixtures.                                                  |
|          16 | `7de6c28d4` | `080443a4c`: fresh approval for each push to `master`/`main`.                                                                                                                                                       | Already integrated. Preserve PVL's separate explicit-commit rule.                                                          |
|          17 | `9b4e57880` | Completed `fc1a40ee6` (row 95): call both Kanidm and Stalwart script constructors with a supplied package in the extracted-services gate. `53eb54739` moved checks; `f11dbc8d1` did not originate the constructors. | Keep the PVL gate. Abird `943caf066` adapted it to Abird's isolated suite; no duplicate registry.                          |
|          18 | `bbaf0c9f1` | `baff28483`, `4b57692d6`, `f482db6de`: moved GIMP MCP and MCPVault to `lib/ext/` and the overlay; retired their root outputs and documented generated-lock ownership.                                               | Already integrated. Abird `2ae667466` took shared guidance back. Keep PVL desktop callers, catalog and newer MCPVault pin. |
|          19 | `04ec89f1a` | `037b20f30` + `c49d5bdb7`: Kache checksum-verifying updater and `2.4.0` pin.                                                                                                                                        | Already integrated; no cache or topology change to replay.                                                                 |
|          20 | `ccf92ee9c` | `ba0088db3` + `a5b532eca`: Computer Use Linux `0.7.64` and MCP for Blender `2.3.3`.                                                                                                                                 | Already integrated. Pins did not enable either tool.                                                                       |
|          21 | `d8a141ba2` | `885fb96f1`: took NVIDIA R620 `620.73.04` at the time.                                                                                                                                                              | Superseded on PVL by `b37092203` below. Preserve the historical acceptance; do not restore R620.                           |
|          22 | `5f55383a4` | Previous receipt: source ledger through `3f363a062` and the then-current inventory of 871 path exceptions.                                                                                                          | Keep as historical evidence, not today's path audit or a change to apply.                                                  |

### Intervening receiver changes: 21 commits to today's base

| Reverse row | PVL SHA     | Receiver change                                                                                                                               | Disposition for today's forward port                                                                                                                                        |
| ----------: | ----------- | --------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
|          23 | `31cb68b56` | Removed the forced IBus Wayland frontend and PVL user autostart override after keyboard-grab failures.                                        | Common behavior already here. Abird `f3f2b0b6d` took the portable setting/comment, not PVL's user config or incident; retain local evidence.                                |
|          24 | `98c04c37d` | Set the Rust development profile to `debug = "line-tables-only"`.                                                                             | Abird `9895e93a0` has the same setting. No replay and no wholesale workspace-manifest copy.                                                                                 |
|          25 | `695bd227b` | Made NVIDIA settings/persistenced versions independent of the driver tag; explicit overrides, cached probes and updater tests.                | Receiver origin of the updater/constructor part of `7ce835939`; retain it.                                                                                                  |
|          26 | `b37092203` | Restored the 595 production driver/open modules (`595.112.13`), with lagging auxiliary sources pinned to `595.112.07`.                        | Receiver origin of the pin part of `7ce835939`; keep this selection, not the previous port's R620 pin.                                                                      |
|          27 | `48dadafb8` | Documented the FA401WV's missing RTD3 power resources and s2idle limit.                                                                       | Already here; `1cb862f5f` took the comment, not a power-policy change.                                                                                                      |
|          28 | `c88071585` | Refreshed PVL's flake inputs; removed the obsolete `llm-agents` treefmt follow.                                                               | `a29f24aef` took seven common lock records. Keep PVL-only nodes and follows; do not import Abird's graph.                                                                   |
|          29 | `9cfd25832` | Bumped Workspace Linux `0.6.6`, Bladebro `4.9.1`, MCPVault `0.18.9` with its runtime lock, Pi pins and Stalwart CLI `2.0.1`.                  | Already here; Abird split the work among `2ae667466`, `e5d34458e` and `6b590ebed`. The CLI pin is not a Stalwart server upgrade.                                            |
|          30 | `9776b3613` | Tailscale `1.106.3`; filter only the two backports now in the release, preserving unrelated patches.                                          | `7f866ffae` took PVL's recipe and pin. No replay or restart.                                                                                                                |
|          31 | `36e0b8c27` | VS Code `1.149.0` and its desktop/server artifact hashes.                                                                                     | Already here; part of `2ae667466`, not a new release on return.                                                                                                             |
|          32 | `29ae270f2` | Quieted build/formatter invocations in Pi, Tailscale and Stalwart CLI updaters; adjusted the Pi argv test.                                    | Present; returned in `e5d34458e`, `7f866ffae`, `6b590ebed` respectively.                                                                                                    |
|          33 | `8bb0bc484` | Followed the unstable Obsidian `electron_43` argument rename while still selecting Electron 45.                                               | PVL desktop override, absent on Abird. Retain; do not replace the unstable overlay.                                                                                         |
|          34 | `e6ea25af3` | Recorded the Tailscale backport filter, configured-package vendor probe and PVL-specific update results.                                      | Abird `7f866ffae` reused the portable guidance. Keep PVL's original evidence and local follow-ups.                                                                          |
|          35 | `b671c8898` | Recorded the `pvl-x2` unsigned SSH copy-back incident.                                                                                        | `049c1dbc9` reused the diagnosis and generic remediation. Keep PVL incident attribution, cache routing and trust policy.                                                    |
|          36 | `c3105b014` | Removed the pgAdmin4 `pg_attver` backport overlay: the selected pgAdmin 9.18 already contains upstream PR 10780.                              | Already here; `a29f24aef` removed Abird's duplicate alongside its input update. Do not reinstate the patch.                                                                 |
|          37 | `b9d94cbcb` | Open logs on retained errors instead of the live tail after failure; advertise the error shortcut.                                            | Original behavior is PVL's. The return delta in `cc9aa307d` is shortcut visibility without an active dashboard and preserving the cancel label when the footer is clipped.  |
|          38 | `a7cf83110` | On an unsigned SSH copy-back, retry the same root once from the signed cache; share source selection across native/agent paths.               | Keep SSH first and signature checking. `049c1dbc9` adds the narrower terminal rejection classifier and negative tests; take that delta, not a new route or trust exception. |
|          39 | `74c8c7e52` | Ignore canonical store-object names such as `libgpg-error` when classifying severity, without altering displayed text.                        | PVL origin; included in `cc9aa307d`. No replay of this rendering fix.                                                                                                       |
|          40 | `463dfd54b` | Reused the Quadlet transition guest for lifecycle coverage, with a separate lingering user.                                                   | `cd2a88829` took PVL's shared VM. Restore its legacy check-name alias in PVL too; both names resolve to the same derivation.                                                |
|          41 | `de5d202be` | Bounded remote swap-recovery guest startup/concurrency; retained six failures, trusted HTTPS and real tailnet SSH checks.                     | Already in PVL; `cd2a88829` took the fixture. No new PVL test or runtime result.                                                                                            |
|          42 | `e9b6cfe2c` | Split build-agent workflows and cached only reachable guest store inputs; kept signed copy-back, activation, rollback and capture retirement. | `cd2a88829` reused the shared fixtures and adapted check registrations/runbook. Keep PVL's registrations and receipt.                                                       |
|          43 | `38e143c37` | Switched the fleet runtime integration test from test-root source inclusions to compiled library modules.                                     | Receiver cutoff; `049c1dbc9` includes this exact fix. Keep the dedicated integration cases, not the intermediate import workaround.                                         |

## Verification and limits

- Compared each of the 288 numbered source SHA entries, in order, with
  `git rev-list --reverse A..B` for its chapter; checked unique IDs, disjoint
  chapters, cutoff ancestry and the two unreachable originals. A first-parent
  walk would omit 33 of the first 174 entries.
- Checked the 29 receiver IDs and direct parents against
  `git rev-list --reverse --parents 016e4679c..38e143c37`: **8 + 21**, no
  merges, missing commits or duplicates. Cross-checked the return mappings
  against Abird's frozen ledger and the port commits' `Pvl-source:` trailers
  where present.
- The December reverse port had a **separate** rewrite, described in
  [Abird's frozen receipt](https://github.com/abird-ai/z/blob/b6f131cf084e46991e543d12e7a8e08181981f40/.agents/docs/notes/tooling/pvl-forward-2026-12-03/README.md).
  In the source repository the backup landing `24e99ced1` and current
  `b6f131cf0` fork at `00e3d74ac` (20 old-only, 19 new-only). The old-only
  Phoenix demo `9f495606a` was dropped. The next six upstream commits and twelve
  reverse-port implementation commits have identical path/mode/object deltas in
  their replayed order; the thirteenth reverse-port commit is the updated
  receipt. These backup SHAs are not additional commits in the frozen 132 or
  part of the November website subtraction.
- Resolved all 11 permalinks and their section anchors against local Git
  objects. The five earlier November ranges account for 539 additional source
  IDs in their linked ledgers. To read a permalink offline, use
  `git show <receipt SHA>:<ledger path>` in the repository named in the link. No
  remote fetch, protected blob, secret patch, build or deployment was needed.
