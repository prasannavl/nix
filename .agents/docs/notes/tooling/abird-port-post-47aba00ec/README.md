# Abird → PVL: `47aba00ec..429df8250`

Receiver: `41dd828747170b9445f80b3168a4ab22d853b138` (includes the separate PVL
opt-in registry redesign). Donor: committed local Abird `master`,
`429df825046693a4c81a52a37827ec00f2ddd7a3`. No merges; **7 commits with portable
changes, 3 product/deployment-only**. No host enrollment, input or image pin
changes. The [previous receipt](../abird-port-post-b6f131cf0/README.md) ends at
this range's parent; no intervening receiver commits since its handoff.

## Commit ledger and integration units

Each applicable row is a logical unit with its accompanying tests; preserve
these source SHAs and original author dates in any landing. All ten commits are
from 2026-12-10 (+08:00).

| Source      | Decision                          | Included or excluded                                                                                                                                                                                                                                 |
| ----------- | --------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `3d5074df7` | Port shared; adapt guidance       | Carry observed CSS screen width across browser queue, intake, parser and GoatCounter; include shared tests and wire docs. Put upgrade/rollback order in the receiver's Nginx guide, not the private operator note.                                   |
| `7f2f6c072` | Skip                              | Product routes, startup hooks, browser checks and package wiring for Abird family sites. No such PVL products.                                                                                                                                       |
| `099962ce0` | Port; adapt receiver test harness | Do not start a flush when entering BFCache. Keep the donor's stronger full-browser restore and acknowledgement assertions unchanged. The opt-in PVL harness supplies a private network namespace with a dummy link instead of rewriting the test.    |
| `38e7769e1` | Port shared                       | Emit one telemetry rate-zone set per HTTP config across independently rendered fragments. Keep single-render defaults and the compatibility preamble. Include shared fixtures and document the inventory-aware API; omit the donor proxy deployment. |
| `e81b2e1c0` | Port                              | Reject asset URLs ending in a slash after decoding the path; do not confuse slashes in a query or fragment with a directory. Include validator tests.                                                                                                |
| `040d1e779` | Port shared                       | Position an already-open popover on hydration. The donor startup assertion needs a private website; exercise the generic helper with real pre-opened DOM instead.                                                                                    |
| `f4b847e00` | Port                              | Optional per-site `collectIndividualPageviews`; preserve unmanaged settings and unrelated collection flags. Include the SQLite tests and their registration.                                                                                         |
| `c5844ed5e` | Skip deployment                   | Named sites opt into individual-hit retention, with private reporting and operational guidance. Does not change shared mechanics or justify enabling retention in PVL.                                                                               |
| `bb71f1181` | Port                              | Forward observed width without inventing height; omit receipt IP for delayed Umami events. Preserve shared tests and attribution caveats.                                                                                                            |
| `429df8250` | Skip                              | Product traffic/signup readers, datasets, rollout sequence and Abird instance acceptance. Keep PVL's package and service selection.                                                                                                                  |

## Shared-tree inventory

Compared by literal path, Git mode and object ID. `lib/ext` is a subtotal.

| Root         | Exact / common | Different | PVL only | Abird only |
| ------------ | -------------: | --------: | -------: | ---------: |
| `ab/`        |      703 / 703 |         0 |        0 |          0 |
| `lib/`       |      109 / 119 |        10 |       62 |         58 |
| ↳ `lib/ext/` |        76 / 76 |         0 |       12 |          0 |
| `pkgs/`      |      506 / 511 |         5 |        8 |        961 |
| `scripts/`   |        30 / 30 |         0 |        0 |         15 |

Before the port, 16 common `ab/` paths differed from this donor tip and one
shared test was missing. The resulting `ab/` tree on both sides is
`a6c358d463868052b600738401f6ef979abc2cbd`. No common mode differences.

[Exception delta](divergence-delta.tsv): replace or insert its 19 rows by `path`
in the [previous TSV](../abird-port-post-b6f131cf0/divergence.tsv). No
deletions. This reconstructs **all 1,119 exceptions** over the 2,467-path union
without duplicating unchanged rows. Four rows account for the registry redesign
since the frozen port (including this harness adaptation); the other 15 are
donor-owned package/identity fixtures. The reconstructed metadata was checked
against both complete trees, not just the changed paths.

From the staged review worktree:

```sh
git diff --cached --stat 41dd82874
git diff --cached --exit-code 429df8250 -- ab
git diff --cached --raw --no-abbrev --no-renames 429df8250 -- ab lib pkgs scripts
```

## Verification and limits

- **BFCache and width:** Full Chrome for Testing 147 restored both pages with
  trusted persisted `pageshow`. The fifth event arrived and the queue drained
  before Forward. With the old unconditional departure flush reinstated, the
  same test failed: four received, one queued, lock held. Offline rows retained
  the visit-time width (390, distinct from viewport 360 and DPR 3) and
  timestamps after close, retry and replay on a 1920-wide screen.
- **Receiver sandbox:** The old harness reached actual restoration but reported
  `navigator.onLine == false`, with one queued event and no held locks. The new
  Linux-only harness runs the original fixture without source substitutions in
  an unprivileged user/network namespace with a dummy interface and no uplink.
  The published `extendedChecks.x86_64-linux.website-telemetry-browser` passed
  both a build and a rebuild. The builder needs user/network namespaces and a
  dummy-link-capable kernel. No change to ordinary checks or host networking.
- **Assets and hydration:** All four static composition tests passed. Against a
  served composed root, `/asset.js` was accepted/200 and `/asset.js/`
  rejected/404. On Firefox 148 with CSS anchors disabled, attachment immediately
  positioned a natively pre-opened panel; scroll, resize, detach and
  initially-closed cases passed. Removing the initial reposition reproduced the
  old misplacement. Chrome's native-anchor path worked without inline overrides.
  No private frontend was built.
- **Nginx:** 120 HTTP assertions passed. Two telemetry-enabled fragments passed
  `nginx -t` with each zone declared once. Exhausting the budget on the first
  hostname produced 429 on the second; rejected batches were not logged.
  Accepted both legacy and width-bearing batches, with and without referrers.
  The shared reader keeps otherwise valid views without out-of-range widths.
- **Analytics:** 42 Python reader/reconciler tests and five event tests each on
  pinned Bun 1.4.4 and Node 24 passed. Additional cursor/older payload,
  downgrade, SQLite and Nix option probes confirmed: no invented historical
  width; `null` leaves retention unmanaged; enabling does not backfill and
  disabling does not purge. Old readers drop whole width-bearing events;
  [upgrade order](../../../../../docs/nginx.md) matters. Provider payloads were
  tested, not live dashboard totals. SQLite JSON boolean `true` in an already
  malformed collection mask can be interpreted as integer `1`; the donor guard
  does not detect this. No repair of existing databases is included.
- **Receiver integrations:** Realized the five x86_64-linux routine selectors
  `lib-nginx-static-sites`, `lib-nginx-phase-projection-routes`,
  `lib-website-page-logs`, `lib-website-adapters` and `lib-umami-website-events`
  (including cache hits). Before/after x2 rendered Nginx config was
  byte-identical; 25 Compose instances, 12 Nginx dependencies and 26 allowed TCP
  ports matched. Evaluated its toplevel derivation offline with IFD disabled; no
  system built.
- **Scope:** Routine and extended selectors match the receiver baseline on all
  three published systems. ARM Linux browser derivation evaluated, not built;
  Darwin still has no extended suites. Changed Nix/Markdown formatting and lint,
  JS syntax and `git diff --check` passed. No full flake check, fleet-wide diff
  lint, extended aggregate, live collector, system build, push or deployment.
