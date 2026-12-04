# Abird → PVL port through `b6f131cf0`

Compared the configured local `abird` remote's committed `master` with PVL
`38e143c37d24f5a45f4c59447dae0fa0eb7ddc2c`. The last PVL receipt (`5f55383a4`)
stopped at `3f363a062`. The first fetch for this audit advanced the stale
tracking ref by 37 commits; the new range contains **132 commits**, not 95. It
includes Abird's December reverse port through this exact PVL base. Feature
branches, uncommitted upstream work and live hosts are not source inputs.

- [December source ledger](commits.md): each SHA, subject, disposition and
  reason; mixed commits name what was taken and what was left behind.
- [Before the port](history.md): earlier ledgers starting before the last port,
  including both replaced website SHAs, and all **29** receiver commits from the
  pre-port base. Across these four chapters there are **420 historical source
  dispositions, 418 reachable** on today's DAG.
- [Path exceptions](divergence.tsv): every common difference and every one-sided
  path under `ab/`, `lib/`, `pkgs/` and `scripts/`, with both Git modes, object
  IDs and reasons. There is no `pkg/` root.

**9 clean, 20 adopted, 103 skipped.** Of the 29 applicable source commits,
**nine required no PVL edit**: `9895e93a0`, `f3978ff0e`, `a29f24aef`,
`2ae667466`, `7ce835939`, `e5d34458e`, `7f866ffae`, `6b590ebed` and `1cb862f5f`.
The other **20** contributed code, tests or guidance. The 103 skips include
`dce9ea6d4`: the Gap3 image pin is intentionally not a PVL input. The host,
user, Terraform, root flake and Cargo manifests are unchanged; all ten common
direct lock records already match.

## After the return port: working-tree parity

The original ledger records the port against its frozen source. The follow-up
synchronized `scripts/lint.sh`, its regression and operator guide, the Kanidm
migration comment, and the Stalwart scenario and regression. Of **1,239 shared
paths** under `ab/`, `lib/`, `pkgs/` and `scripts/`, **1,226 match in bytes and
Git mode** (previously 1,221/1,238). All 581 `ab/` paths and all 30 common
scripts match. The Stalwart regression is now a common path, not a z-only file.

With the versioned catalog, 19 of the 20 files under `pkgs/ext/stalwart-server/`
match exactly. Only the test command in `default.nix` differs: PVL runs the
offline CLI and helper checks; z automatically tests the patched image and
`stalwart-upstream-0_16_27`. Gap3 selects that record directly from
`sources.nix`. The digest, patched image and test runner are unchanged; a
compatibility pass is not OSS qualification.

Both worktrees passed the diff-lint, Kanidm CLI metadata, and Stalwart CLI and
helper checks offline. The shared shell regression rejects matching JSON from a
failed query. Mock runs checked the two-image order and that a wrong archive
hash fails before Nix or Podman runs; no live image was tested.

## Logical units

| Unit                          | Source                                                          | Result in PVL                                                                                                                                                                                                                                                                                                 |
| ----------------------------- | --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Packaging and diff lint       | `3d2b5fc4e`, `a37ae09cd`                                        | Final-only Rust patch hook with its extraction tests; literal package watches select lint on changes, deletions and renames. No web bundle caller or private package membership.                                                                                                                              |
| Kanidm                        | `02734b776`, `fbb55c18e`, `6b00a2d51`, `500fbbed1`, `eaeec6011` | Paired 1.12.2 server/CLI, singleton release cleanup, UUID manager and SCIM reference verification. Correct the POST body as well as the read shape. No PVL host selects the server. [Intermediate pins, restore gates and parser evidence](../../lib/kanidm-1-12-upgrade.md).                                 |
| Forgejo                       | `bea9a11b6`                                                     | Require `healthUrl`. Wait for a direct HTTP 200 within the original readiness budget before OIDC/CLI. PVL has no Forgejo deployment; verified the wrapper with an explicit synthetic loopback URL.                                                                                                            |
| OpenDesign                    | `0a21ba5a4`, `e637181c0`                                        | 0.27.2 and stock Node 24 (≥24.22.0); keep managed BYOK, saved provider choices and the native SQLite rebuild. For the existing x2 service, keep a stopped-daemon state backup paired with the old image.                                                                                                      |
| Z-Push                        | `5f59ca903`                                                     | 2.7.7, consolidated timezone handling, CalDAV deletion and expired-token handling. Removed the upstreamed CardDAV patch; ported the PHP fixtures with host-neutral instructions.                                                                                                                              |
| Stalwart                      | `d691351c3`, `dce9ea6d4`, `16bb8f9d0`, `ceb9dc700`              | Keep patched 0.16.11 and the already-current CLI 2.0.1. Ported the CLI behavior scenario as a manual, rootless, no-pull test for a separately qualified archive. Watch the same CLI/helper paths, but run only the available offline checks by default. No Gap3 registry pin or production image replacement. |
| Repository checks             | `943caf066`, `cd2a88829`                                        | Test standalone components without their owners' tests and fail on a broken fixture scan. Cover omitted `checksFor` and both Stalwart constructors. Restore the former Quadlet check name as an alias, not another VM.                                                                                        |
| Host-manager                  | `049c1dbc9`, `cc9aa307d`, `67622b8d1`                           | Keep SSH first. Only the final canonical-path signature failure permits retry of the same closure with existing trust. Keep retained errors visible without a dashboard; preserve the cancel hint. Document the caller GC window without claiming a runtime fix.                                              |
| Already present or mechanical | `9895e93a0`, `f3978ff0e`, `a29f24aef`–`1cb862f5f` (see ledger)  | Keep PVL's input graph, pgAdmin overlay removal, extension pins/updaters, workspace profile, NVIDIA 595 selection and hardware policy. Use the portable IBus comment; retain the original local incident note.                                                                                                |

Private products, publication/controller workflows, website families, Abird-only
services and backup or rollout policy were not imported. A host acceptance
receipt is evidence about that host, not about PVL.

## Corrections found by running the port

These are **reverse-port candidates**, not commits missing from this PVL
candidate. All five have a specific failure or parser contract behind them.

| Area           | Why the upstream bytes were not kept                                                                                                                                                                                                                              |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Kanidm SCIM    | Verification handled `linked_group` as a singleton, but the first POST still emitted a string list rejected by 1.12.2. Send the accepted object; retain the array for the separate v1 PUT.                                                                        |
| Forgejo        | In `if main apply`, Bash suppresses `errexit`. A failing health wait otherwise allowed OIDC discovery and OAuth reconciliation. Propagate the timeout explicitly.                                                                                                 |
| Rust packaging | The workspace adapter treated the build it had just generated as caller-supplied and rejected `finalPrePatch`. Keep the rejecting guard for opaque supplied builds, not generated ones; test check identities as well as the output.                              |
| Diff lint      | With a clean tree and `--diff --base HEAD`, file lint fell back to the last commit, but package deletion selection still used `HEAD`. A deletion-only commit selected nothing; a rename out of a watched directory missed the old owner. Use one effective range. |
| Host-manager   | The key reader can outlive the workflow. Keep the shortcut during a dashboardless wait, but clear the live region at finish so a later redraw cannot append a hint to the final summary.                                                                          |

## Byte, mode and path audit

| Root       |    Exact / common | Different | PVL only | Abird only |
| ---------- | ----------------: | --------: | -------: | ---------: |
| `ab/`      |         574 / 581 |         7 |        0 |          0 |
| `lib/`     |         109 / 118 |         9 |       54 |         42 |
| `pkgs/`    |         497 / 509 |        12 |        2 |        897 |
| `scripts/` |           29 / 30 |         1 |        0 |          8 |
| **Total**  | **1,209 / 1,238** |    **29** |   **56** |    **947** |

All **1,032** exceptions have a disposition. No common file type or mode
differs. Repeated fetches, including after review fixes, returned
`b6f131cf084e46991e543d12e7a8e08181981f40`.

Baseline against the same source tip: **1,196 / 1,231** common paths exact; 35
different, 57 PVL-only, 954 Abird-only. Same-path counts are not whole-directory
counts: adding the missing shared Z-Push fixtures converts formerly one-sided
paths to common ones. All six symlinks match in type and target. The protected
fixture was compared by Git metadata only, without opening it.

- `ab/`: all 581 paths and modes agree. Byte differences are confined to
  reviewed fixes and their tests/docs. In particular upstream's Kanidm verifier
  accepts the new singleton reference but its helper still **creates with an
  array of strings**; the matching 1.12.2 parser rejects that shape. The
  separate v1 attribute PUT continues to require a string array. Bringing these
  fixes back to Abird would restore byte parity without reinstating the
  failures.
- `lib/ext/`: **75 of 76 common files** match. The Stalwart CLI recipe, updater
  and pin are exact; only its existing test differs, to exercise the actual
  pinned CLI parser offline. Twelve PVL-only files implement local choices;
  there are no Abird-only files here. Outside `lib/ext`, `lib/tests/default.nix`
  registers the fallback regression (the Quadlet aliases match). The seven
  repository-owned differences are overlay selections (`default`, `unstable`),
  locale/network/builder policy, `repo-checks.nix`, and the nginx adapter
  acceptance test. Identity-prefixed tests count as one-sided even when
  equivalent.
- `pkgs/`: Host-agent (**155 paths**) and OpenDesign match in full.
  Host-manager’s signed-cache retry path and integration tests match; only
  final-summary rendering and its regression differ. The catalog/manifest and
  two Cloudflare guidance files belong to their repository. Kanidm keeps the
  locked vendor name, stronger source/vendor mock assertions and an updated EOL
  comment. Z-Push differs only in the test instructions. Stalwart's
  qualification surface is deliberately not identical. See the TSV for every
  one-sided package path rather than treating the private package catalog as
  missing common code.
- `scripts/`: the only different common script is `lint.sh`, for the corrected
  fallback selection. The eight Abird-only paths are ACME/mail operations,
  desktop publishing/forwarding and Abird update-policy tests.

To reproduce the inventory in the candidate worktree while it is staged:

```sh
git rev-list --count 3f363a062..b6f131cf0
git diff --cached --raw --no-abbrev --no-renames b6f131cf0 -- ab lib pkgs scripts
git diff --cached --stat 38e143c37
```

The raw diff is oriented **Abird → candidate**: `A` is PVL-only, `D` is
Abird-only. Compared the union of `ls-tree` and stage-zero `ls-files` entries,
then cross-checked against that raw diff; exact rows are omitted from the TSV.
An old exception was reused only after checking its mode/blob fingerprint.
Verified working bytes and symlink targets against the index, using size,
timestamp and unchanged Git metadata rather than opening the protected fixture.

## Verification and limits

- **Packaging:** 90 native-context assertions with mocks and again with pinned
  Nixpkgs/Crane, and eight related Rust packaging suites. Checked exported
  names/`functionArgs` (21 Rust and 94 package-helper exports) and unchanged
  build identities with the hook omitted. Synthetic Git fixture covered watches
  on exact paths/directories, overlapping watches, committed/unstaged deletions,
  both sides of renames and unrelated siblings. The registered
  `lib-lint-diff-packages`, `lib-lint-markdown` and `lib-lint-no-ifd` checks
  passed offline. No repo workload was built to test package selection.
- **Kanidm / Forgejo:** 40 Kanidm helper tests, CLI metadata and normalization;
  realized the 1.12.2 image and matching CLI, inspected the UI layer and
  exercised CLI help. Separate offline SCIM reference parser probe and
  generated-wrapper tests; not an authenticated DB migration. All eleven Forgejo
  helper tests passed, including the registered check and the conditional-call
  timeout regression. No production OIDC or Forgejo socket access.
- **OpenDesign:** 87 managed-provider/config/preference source tests on Node
  24.22.3 and a separate native SQLite rebuild, integrity and teardown check.
  The full managed-provider image was evaluated, not realized or booted. No PVL
  project state migrated.
- **Z-Push:** built Z-Push 2.7.7 and AWL 0.65; all five patches applied with
  zero fuzz. Linted 229 PHP files; DAV and timezone fixtures passed with and
  without `intl` on PHP 8.4.28. Also checked extensionless CardDAV records and
  incremental ETags. No device or production mail server.
- **Components / VMs:** realized the seven affected PVL extraction checks
  offline; exercised scanner match, no-match and error. Both Quadlet check names
  evaluate to the same derivation. No full VM run for a check-name alias.
- **Host-manager:** 29 focused tests, including six mocked copy-back outcomes;
  package formatting and scoped Clippy passed. The post-summary fix passed 124
  scoped offline tests; its regression failed on the upstream behavior. No live
  SSH/cache transfer: offline verification checks closure presence, not renewed
  attestation of an already present object.
- **Stalwart:** Ran the exact generated watched-path lint command from the
  package directory. Checked pinned CLI command forms with a negative control,
  all four release hashes, 36 helper tests, and five refusal paths in the manual
  runner. Test metadata does not change the production image derivation. The
  real server/CLI scenario **did not run**: there is no separately qualified OSS
  archive. Matching tag, Nix license metadata and absence of a runtime license
  key are insufficient.
- **Combined checks:** realized the three lint checks plus the Forgejo, Kanidm
  helper/normalization and Stalwart helper checks together on the candidate with
  IFD disabled. Changed Nix, shell and docs checked with the repository
  formatter/linter tools. Deadnix in repository mode returns success and warns
  about forwarded Rust-helper formals. `git diff --check` passes outside the two
  upstream PHP patch files; their literal unified-diff context contains
  whitespace diagnostics, and both patch blobs are exact. No fleet-wide lint,
  whole-flake check, system build, deployment, migration, commit or push.

## Remaining decisions

For Stalwart, supply independently verified AGPL-only archive bytes and their
SHA-256 for the patched release and the proposed migration target, or explicitly
build the matching non-enterprise artifacts. Run the
[isolated CLI check](../../apps/stalwart-cli-oss-qualification-2026-12.md) on
each. A pass would qualify CLI behavior only, not datastore migration or patch
retirement. No image, patch or deployed server was replaced by this port.

At this cutoff no other ready shared source change was identified. No reverse
write was made to `abird`. The five regression fixes above are the first
candidates for a reverse port; the CLI parser checks, Kanidm vendor naming/test
assertions and host-neutral Z-Push instructions are also portable. Source
integration and live qualification are separate gates.
