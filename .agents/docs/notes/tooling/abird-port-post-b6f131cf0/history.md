# Abird → PVL retrospective through `ee9e9c361`

The **previous** port started at PVL `38e143c37` and ended with receipt
`2cd6a7b0b` for Abird through `b6f131cf0`. The **current** port starts at PVL
**`ee9e9c361`**, after seven more receiver commits. Its Abird source range is
`b6f131cf0..47aba00ec` (94 commits); none is counted below as a new PVL landing.

## Before the previous port

The [prior receiver ledger][history] covers all 29 commits in
`016e4679c..38e143c37`: seven earlier port commits and their receipt
`5f55383a4`, then 21 intervening PVL changes. Its last row, `38e143c37`,
switched the fleet build-runtime integration test from source-file inclusions to
compiled library imports. That commit is the **excluded base** of the receiver
table below, not part of the previous port. The
[43-row ledger in the opposite direction][reverse] records what Abird took from
PVL through that same base.

### Complete historical Abird source ledgers, oldest first

Each link is pinned to the PVL commit that recorded the individual source
decisions. These are **source** counts, not receiver commit counts.

| Abird range (lower bound excluded) | Entries | Original ledger                                                |
| ---------------------------------- | ------: | -------------------------------------------------------------- |
| `13dafcded..070011e29`             |     452 | [November ledger][nov]                                         |
| `070011e29..c735a7247`             |      64 | [November follow-up][follow]                                   |
| `c735a7247..d968b3885`             |       9 | [First tail][tail1]                                            |
| `d968b3885..f20876d35`             |       9 | [Second tail][tail2]                                           |
| `f20876d35..46c3b6298`             |       5 | [Third tail][tail3]                                            |
| `46c3b6298..39c711a7a`             |     174 | [Rows 1–174, including merges][nov25]                          |
| `39c711a7a..12fb4d8cd`             |      47 | [Rows 175–221, including the two original websites][originals] |
| `12fb4d8cd..3f363a062`             |      67 | [Rows 222–288, starting with the replacements][replacements]   |
| `3f363a062..b6f131cf0`             |     132 | [Rows 289–420: previous port][previous]                        |

After the fork at `4b642fc06`, HiState row 220 `81948d9b0` became row 222
`1ab0e5334`; Abird website row 221 `12fb4d8cd` became row 223 `8f9604ecf`. All
four were skipped as product changes. Keep the originals in the receipts: since
`46c3b6298` there are **420 decisions, 418 reachable commits** through
`b6f131cf0`. The five earlier ranges are separate. The
[December reverse-port rewrite][rewrite] is also separate: old base `fef8785ca`
→ `64fbdc201`, old landing `24e99ced1` → `b6f131cf0`, demo `9f495606a` dropped.
Its backup-only SHAs are not extra rows in the 132.

## Receiver ledger: `38e143c37..ee9e9c361`

### Previous landed port — 15 changes and one receipt

|  # | PVL commit  | Abird source                                       | What landed on PVL                                                                                                                                                                                                                                                 |
| -: | ----------- | -------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
|  1 | `08ef36cd7` | `3d2b5fc4e`                                        | Rust `finalPrePatch` affects the generated final package and `checks.build`, not dependency or member builds; opaque supplied builds reject it.                                                                                                                    |
|  2 | `82473afd8` | `a37ae09cd`                                        | Exported package watch paths; one diff base selects owners on deletions and both sides of renames without passing missing files to file linters.                                                                                                                   |
|  3 | `bc793d8b8` | `02734b776`, `fbb55c18e`, `eaeec6011`              | Paired Kanidm server and CLI at 1.12.2, matched the locked vendor name and removed the separate Gap3 selector. Documented the 1.11.2 database bridge; no migration.                                                                                                |
|  4 | `2945e51a8` | `6b00a2d51`                                        | Kanidm apply and verify resolve service-account manager UUIDs before declaring drift; lookup failure is not permission to overwrite.                                                                                                                               |
|  5 | `494ff012d` | `500fbbed1`                                        | SCIM create sends one linked-group object. Verification accepts singleton and older array responses; the separate v1 update still sends a string array.                                                                                                            |
|  6 | `2ce46ed61` | `bea9a11b6`                                        | Forgejo requires a direct HTTP 200 within the readiness budget. Timeout returns before OIDC discovery or CLI reconciliation, even under a shell conditional.                                                                                                       |
|  7 | `4a1b1c144` | `0a21ba5a4`, `e637181c0`                           | OpenDesign 0.27.2 uses stock Node 24 (≥24.22.0) instead of a private runtime pin; native SQLite still builds against matching headers.                                                                                                                             |
|  8 | `30401fb82` | `5f59ca903`                                        | Z-Push 2.7.7 drops the upstreamed CardDAV patch, consolidates timezone handling and tests CalDAV deletion and expired-token recovery with locked PHP.                                                                                                              |
|  9 | `12051150f` | `d691351c3`, `dce9ea6d4`, `16bb8f9d0`, `ceb9dc700` | Stalwart runs pinned CLI/helper checks offline by default. The manual scenario accepts a versioned 0.16.27 target or a hash-checked archive. The Gap3 deployment pin was **not** adopted; patched 0.16.11 stayed in place. Compatibility is not OSS qualification. |
| 10 | `7f52956c7` | `943caf066`                                        | Extracted components exclude owner tests but keep caller fixtures intact. Scans fail on read errors; consumer checks cover omitted `checksFor` and both Stalwart runtime modes.                                                                                    |
| 11 | `aeba63c45` | `cd2a88829`                                        | Restored the old Quadlet generator-lifecycle check name as an alias of the transition derivation, not a second VM.                                                                                                                                                 |
| 12 | `eeb0bd15c` | `049c1dbc9`                                        | Narrowed the existing SSH-first copy-back retry to a terminal signature rejection for a canonical store object; same closure and trust policy.                                                                                                                     |
| 13 | `bf0fe8ede` | `cc9aa307d`                                        | Retained-error shortcut stays visible during dashboardless waits; clipped footers keep the cancel hint. Workflow completion suppresses late redraws over the summary.                                                                                              |
| 14 | `b0a0b682a` | `67622b8d1`                                        | Documented why a caller's unrooted derivation can disappear between evaluation and copy. No runtime GC fix.                                                                                                                                                        |
| 15 | `ad1885c1d` | `f3f2b0b6d`                                        | Reworded the stock IBus frontend comment. The behavioral change was already in PVL `31cb68b56`; no desktop setting changed here.                                                                                                                                   |
| 16 | `2cd6a7b0b` | Receipt through `b6f131cf0`                        | Added the [receipt][receipt], complete source ledger, receiver history and path exceptions. The 132 decisions were 9 clean, 20 adopted, 103 skipped; this commit changed documentation only.                                                                       |

Abird subsequently took PVL corrections back from candidate **tree**
`6b22385d8`, not by replaying these 16 receiver commits. Its
[return receipt][return] and [56-path ledger][returnpaths] at `973e1b7e3`
document which changes went back and which repository kept its own behavior.
That receipt is in the **current upstream range**, not a PVL commit.

### After the receipt — seven local PVL changes, not part of either port

|  # | PVL commit  | Receiver change and relevance at the current start                                                                                                                                                                        |
| -: | ----------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 17 | `5c00ecf06` | Warning-only fleet diagnostics get an amber “view warnings” hint; retained failures still get red. Abird cherry-picked this as `ae7652f4c` with identical changes to all four paths. Already on PVL; do not port it back. |
| 18 | `02e9c1372` | Removed the Electron 45 override after vault-open crashes; kept unstable Obsidian, its desktop entry and upstream Electron 43 slot. PVL desktop choice.                                                                   |
| 19 | `c86a697ff` | Added `auto-power-profile` and an opt-in NixOS module. Observed power transitions select saver on battery and balanced on AC; startup only establishes a baseline. No host enabled here.                                  |
| 20 | `04f198ad3` | Enabled the watcher on `pvl-a1` only. This is the host opt-in, separate from packaging.                                                                                                                                   |
| 21 | `39de052b8` | Added `bun` to the common package list for `pvl-a1`, `pvl-l5` and `pvl-x2`, not guests. A host tool, not Abird's Bun package builder or pin.                                                                              |
| 22 | `c07437aee` | Those three hosts trust their configured Tailscale interface for all local ports; tailnet ACLs, not per-port host rules, gate that traffic. PVL host policy.                                                              |
| 23 | `ee9e9c361` | Removed the watcher's ordering after power-profiles-daemon (PPD) to break a boot cycle. It still wants PPD and starts after D-Bus and UPower. **Current port start**, not a port commit.                                  |

Checked the ordered IDs and direct parents against
`git rev-list --reverse --parents 38e143c37..ee9e9c361` and inspected the
non-secret diffs: **23 commits, no merges, no gaps**. This retrospective creates
no receiver commits; any new commit requires user authorization.

[history]: https://github.com/prasannavl/nix/blob/2cd6a7b0b4d83afbaf04f5cde3141b177a1ca4ed/.agents/docs/notes/tooling/abird-port-post-3f363a062/history.md
[reverse]: https://github.com/abird-ai/z/blob/b6f131cf084e46991e543d12e7a8e08181981f40/.agents/docs/notes/tooling/pvl-forward-2026-12-03/commits.md
[nov]: https://github.com/prasannavl/nix/blob/02f40ac20d435460fd5b4c7b360eee3cbb9bd8c9/.agents/docs/notes/tooling/abird-port-2026-11/commit-ledger.md
[follow]: https://github.com/prasannavl/nix/blob/40dac5f5fd3fd751855786caa27ec79f12c0d00c/.agents/docs/notes/tooling/abird-port-2026-11-followup/commits.tsv
[tail1]: https://github.com/prasannavl/nix/blob/0d1d1ee665d66e2c2c71e14d6abb908f6e6435e9/.agents/docs/notes/tooling/abird-port-2026-11-followup/tail-audit-2026-11-16.md#per-commit-disposition
[tail2]: https://github.com/prasannavl/nix/blob/2f100c51c80c8f70ddbdbad8d515ee92f90afebc/.agents/docs/notes/tooling/abird-port-2026-11-followup/tail-port-2026-11-17.md#commits
[tail3]: https://github.com/prasannavl/nix/blob/c21c683be97311d976c5922aca001371c410f40f/.agents/docs/notes/tooling/abird-port-2026-11-followup/tail-port-2026-11-17b.md#commits
[nov25]: https://github.com/prasannavl/nix/blob/65e7f420affe29b61cf9d17d74afc8dddbb23027/.agents/docs/notes/tooling/abird-port-2026-11-25/commits.md
[originals]: https://github.com/prasannavl/nix/blob/e3734fd70712716b985429fdd489a55c7623ac71/.agents/docs/notes/tooling/abird-port-post-39c711a7a/commits.md
[replacements]: https://github.com/prasannavl/nix/blob/5f55383a4a8152cc0ed2611e0e775c2928573070/.agents/docs/notes/tooling/abird-port-post-12fb4d8cd/commits.md
[previous]: https://github.com/prasannavl/nix/blob/2cd6a7b0b4d83afbaf04f5cde3141b177a1ca4ed/.agents/docs/notes/tooling/abird-port-post-3f363a062/commits.md
[rewrite]: https://github.com/abird-ai/z/blob/b6f131cf084e46991e543d12e7a8e08181981f40/.agents/docs/notes/tooling/pvl-forward-2026-12-03/README.md
[receipt]: https://github.com/prasannavl/nix/blob/2cd6a7b0b4d83afbaf04f5cde3141b177a1ca4ed/.agents/docs/notes/tooling/abird-port-post-3f363a062/README.md
[return]: https://github.com/abird-ai/z/blob/973e1b7e38f5bb9c8f8737f173d9afcb18ce47ac/.agents/docs/notes/tooling/pvl-return-from-b6f131cf0/README.md
[returnpaths]: https://github.com/abird-ai/z/blob/973e1b7e38f5bb9c8f8737f173d9afcb18ce47ac/.agents/docs/notes/tooling/pvl-return-from-b6f131cf0/paths.tsv
