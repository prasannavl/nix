# Abird → PVL: `b6f131cf0..47aba00ec`

**Receiver:** `ee9e9c36198c951bda627d036da306ad6b6ce6a4`. **Source:** committed
`master` of the configured local `abird` remote,
`47aba00ec92c3d0bf40f43607e533f1372508a22`. The
[previous receipt](../abird-port-post-3f363a062/README.md) closed at
`b6f131cf0`; refreshing the tracking ref found **94 commits, no merges**.
Feature branches and uncommitted donor work are not alternative inputs.

- [Every source commit](commits.md): **18 clean, 31 adopted, 45 skipped**. Each
  row gives the subject, included units and exclusions. Of the 49 applicable
  commits, 13 were return ports of changes already implemented in PVL (rows 1–12
  and 14); their changelogs are not 13 new implementations. The clean-tree lint
  fallback now also has an explicit line in the local tooling note. Row 84 was
  already present as an uncommitted edit on primary `master`.
- [Before this port](history.md): previous upstream ledgers and **all 23
  receiver commits** from before the last port: 15 implementation/guidance
  changes, their receipt and seven intervening local commits.
- [Path-by-path exceptions](divergence.tsv): both object IDs, both Git modes and
  why the difference is retained. [Review findings](review.md): reproduced
  upstream behavior, including the cases where exact bytes do **not** mean a
  passing runtime test.

## Landing and reverse-port boundary

The port landed on PVL `master` as 15 signed commits (`ee9e9c361..c9e2e8c65`),
each with `Abird-source` trailers. The tree at `c9e2e8c65`,
`3c17593fe8705e89de697d0b7636a2ba6fe2bb53`, matches the reviewed candidate
exactly, including the pre-existing `AGENTS.md` edit. The parity table and TSV
below describe **that tree**, not subsequent PVL work.

`5dd9cdd8d` is the separate extended-registry refactor. Against the same donor,
`lib/` now has **109/119 exact, 10 different, 62 PVL-only, 58 Abird-only**. Only
four inventory entries changed:

- `lib/extended-checks.nix` still differs: it now merges shared and injected
  suites, reserving `all` and rejecting name collisions.
- `lib/tests/repository/default.nix` now exercises registry composition in the
  existing routine flake contract test, without executing opt-in suites.
- `lib/tests/repository/{extended-checks,website-telemetry-browser}.nix` are new
  neutral files: the registry contract and the extracted browser fixture.

Routine names and **all extended derivation IDs** matched the port on every
published system. The root callback remains optional; a strict legacy callback
can still supply its own `all`. The fixture contract, Bun and browser outputs
were realized on x86_64-linux. Offline diff lint from `ee9e9c361` passed,
including all seven host evaluations and the affected package checks; no system
was built. The locked two-D1 aggregate limit below remains.

For the reverse port at Abird `47aba00ec`, take the neutral Bun and two-D1
fixtures alongside the shared registry changes. Move the six product leaves to
`lib/tests/repository/abird/extended.nix`, injected by Abird's `flake.nix`. Keep
the other five names; change product `website-portability` to
`abird-website-portability` in `docs/website-packages.md` and any qualification
callers. The old selector will still succeed but exercise only the synthetic
fixture. Expected Linux result: **9 leaves + `all`**. No Abird change was made.

## Logical port units

| Unit                                | Source anchors                                                                                                                   | Scope in PVL                                                                                                                                                                                                                            |
| ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Package construction and static web | `de4acf044`, `feda31c16`, `e15045f1f`, `0da26138f`, `287752fe9`, `ac60f0511`                                                     | Command installation, safe static composition, asset validation, package namespaces and updated `hello-node`, `hello-web-static` and `llmug-hello`. Preserve other callers and package membership.                                      |
| Bun and portable releases           | `230ecd68f`, `f21549aa6`, `50c4c3f30`, `a3e3a1384`, `e4b34335d`, `14fc5aa41`                                                     | Locked unstable Bun; acquire the restored dependency tree, then build offline; static roots, Solid helpers, native SQLite/PostgreSQL and Worker D1/Hyperdrive targets. No private websites, schema, host enrollment or stale pack hash. |
| Website services and origin         | `0805040f5`, `ae27d4588`, `05fbcba9f`, `61dc8ab6a`, `ef773382d`, `17c552687`, `7ae623ebf`, `69032c638`, `f93ee53c3`, `8ea202eb7` | Injectable uauth, website declarations, Podman projection, Nginx serving/authorization and host-group resolution. No private identity executable or PVL host opt-in.                                                                    |
| Observability and analytics         | `2d1219fc5`, `59ed39374`, `a6c33c618`, `3c5e4ff1d`                                                                               | Vector, dashboards, GoatCounter/Umami adapters, bounded browser telemetry and reader recovery. No fleet rollout, public records, credentials or signup producers.                                                                       |
| Stack and database policy           | `29fac6e68`, `7e79f6851`, `a6c33c618`, `46b959c05`                                                                               | Named domains, ingress fragments, placement-scoped protection, TLS database admission/reconciliation and portable tests. Preserve x2 routing and HBA policy.                                                                            |
| Updater and verification            | `3130094b6`, `eb12df42e`; tests from the units above                                                                             | Discover tracked shared Compose pins independently of host overrides. Keep routine shared checks, extracted consumers and opt-in Linux Bun/Worker/browser suites; use neutral fixtures in place of private site dependencies.           |
| Operator guidance                   | `68e570a71`, `49984294e`, `e2f309040`, `be681b55a`, `21e6b5134`                                                                  | Common ignore/store-hygiene rules, portable build/operation guides, Bun hash caveat and Stalwart OSS decision gates. Neither a Stalwart pin nor a patch changed.                                                                        |

## Tree parity

| Root         |    Exact / common | Different | PVL only | Abird only |
| ------------ | ----------------: | --------: | -------: | ---------: |
| `ab/`        |         702 / 702 |         0 |        0 |          0 |
| `lib/`       |         110 / 119 |         9 |       60 |         58 |
| ↳ `lib/ext/` |           76 / 76 |         0 |       12 |          0 |
| `pkgs/`      |         506 / 511 |         5 |        8 |        956 |
| `scripts/`   |           30 / 30 |         0 |        0 |         15 |
| **Total**    | **1,348 / 1,362** |    **14** |   **68** |  **1,029** |

All 1,111 exceptions across the 2,459-path union have a disposition. No common
path differs in type or mode. All six common symlinks match; eight more exist
only in the donor’s website packages.

The comparison uses **literal path, file kind, Git mode and blob**, including
symlink target bytes. `lib/ext/` is a subtotal; there is no `pkg/` root. The
full shared `ab/` tree object is `738a5b9216692731c312349839dee9f7888b2127`.
Baseline vs the same donor tip: **1,199 / 1,240 common paths exact**, 41
different, 62 PVL-only, 1,151 Abird-only. A file moved to a receiver identity
directory remains one-sided at both literal paths; it is not counted as an exact
match. The protected fixture was compared only by Git metadata.

- The nine remaining common library differences are
  `lib/{extended-checks,repo-checks}.nix`,
  `lib/overlays/{default,unstable}.nix`,
  `lib/profiles/policy/{locale,network,nix-builder}.nix`,
  `lib/tests/default.nix` and
  `lib/tests/repository/nginx-phase-projection-routes.nix`. The root engine and
  `config-family.nix` test match upstream; the differing registries include the
  portable checks without requiring private product tests. `lib/ext` has twelve
  PVL-only desktop/editor/media/voice paths, no donor-only file. See the TSV for
  mapped `repository/{abird,pvl}` fixtures as well as exact same-path deltas.
- Five common package files differ: `pkgs/manifest.nix`, `pkgs/README.md`,
  `pkgs/cloudflare-apps/{README.md,llmug-hello/README.md}` and
  `pkgs/ext/stalwart-server/default.nix`. These represent catalog membership,
  Worker/Terraform guidance and the offline CLI/helper gate. All 19 other
  Stalwart paths match, as do the complete host-agent and host-manager packages.
  A matching release digest or a passing CLI test does not qualify an OSS server
  or migration.
- All common scripts match. Donor-only scripts operate the private
  mail/certificate, desktop or website deployments or test donor-specific update
  policy. The large package-only tail is mostly private services, protocols and
  websites; general-purpose examples/tools deliberately outside PVL’s catalog
  are identified separately, not called private code by default.
- No PVL host, stack declaration, user, lockfile, Cargo manifest, Terraform
  state, key or product was replaced with donor policy. Do not confuse exact
  portable modules with identical deployments.

Reproduce the frozen port independently of the current branch or index:

```sh
git rev-list --count b6f131cf0..47aba00ec
git diff --exit-code 47aba00ec c9e2e8c65 -- ab
git diff --raw --no-abbrev --no-renames 47aba00ec c9e2e8c65 -- ab lib pkgs scripts
git diff --stat ee9e9c361 c9e2e8c65
git diff --raw --no-abbrev --no-renames c9e2e8c65 5dd9cdd8d -- ab lib pkgs scripts
```

In the donor → receiver diff, `A` is PVL-only and `D` is donor-only. The last
command gives the follow-up delta to the original inventory, including blob IDs.

## Verification and limits

- **Existing consumers:** `pvl-x2.config.system.build.toplevel.drvPath`
  evaluated offline without IFD; no system built. Firewall settings (including
  `tailscale0`), 25 Compose names, 12 Nginx dependencies and route/vhost data
  matched the pre-port receiver. Rendered vhosts differed only in blank lines.
  In an isolated runtime, the complete config passed `nginx -t`; all 12 mock
  upstreams, default 404 and status 200 worked. No live host was contacted.
- **Portable services:** 115 Nginx HTTP assertions, real log reopen/retirement
  and Vector histogram checks; 39 Python analytics tests and five event tests on
  both pinned Bun 1.4.4 and Node 24. PostgreSQL 18.7 disposable rehearsal: 29
  probes, including 16 expected denials. Real file rotation → Vector agent →
  mTLS hub exercised with Vector 0.59.0 rather than pinned 0.62.0; no end-to-end
  Victoria storage or real blackbox probe acceptance. Bun 1.3.13 timed out in an
  event test; it is not the selected package.
- **Packaging:** offline fixture built a Bun executable, zero-reference static
  and composed roots, and a source-linked local package. Changing linked source
  changed output without changing the dependency hash. Static ownership/asset
  fixtures, Solid prerender helpers and 84 Rust native-context assertions
  passed. The two static example packages built and matched source assets; all
  three constructors evaluated. Node CLI ran with cached `picocolors`; the full
  Node package build was not run.
- **Local checks:** 54 image-updater tests, both Stalwart mock regressions and
  out-of-repo wrapper invocation passed. Nine routine checks including PVL Nginx
  route validation, Podman updater, stack/family, uauth, PostgreSQL policy and
  analytics were realized offline with IFD disabled. Existing x86_64-linux root
  package, app and shell names were preserved. Extended suites are opt-in rather
  than runtime dependencies of ordinary hosts.
- **Integration and extended checks:** Exercised extracted
  runtime/services/stack consumers, synthetic website adapters, duplicate
  ingress rejection and active/standby isolation. All three published platforms'
  dev-shell derivations evaluate; x86_64-darwin is not published by either
  receiver snapshot. On x86_64-linux all 126 original routine check names
  remain, with nine additional checks. Bun reproducibility and sandboxed
  headless telemetry passed; the latter needed an explicit initial browser
  network state on loopback and did not exercise actual BFCache restoration. See
  [the full-Chrome result](review.md). The final two-D1 portability suite
  evaluated on both Linux architectures. On x86_64 the packaged Worker passed
  its migration, independent write/read and asset-fallback checks in an isolated
  loopback namespace with cached public Wrangler 4.92.0, Miniflare 4.20260515.0
  and workerd 1.20260515.1. Three negative controls (swapped bindings, shared
  storage and broken fallback) failed as intended. The final locked Wrangler
  4.93.0 closure was not cached: the offline dry-run for `all` would build 1,313
  derivations. That aggregate was not realized.
- **Formatting and scope:** changed Nix, shell, Markdown and JSON checked with
  repository tooling; `git diff --check` passed. No full flake/fleet-wide lint,
  system build, deployment, live registry pull, migration, cross-filesystem
  cold-cache comparison or physical ARM qualification. Repeated fetches,
  including the closing check, found no additional commits.

**Port queue at this cutoff:** no outstanding shared source commit. The
reproducible issues in [review.md](review.md) are candidates for a fix in the
shared source followed by a new port. They are not claims that every optional
feature is production-qualified.
