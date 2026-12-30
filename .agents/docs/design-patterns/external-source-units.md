# External Source Units

## Scope

Canonical layout, discovery, reporting, and update rules for externally sourced
derivations under `lib/ext/` and `pkgs/ext/`.

## Ownership

Management style decides the root, not the other way around. Registration in
`pkgs/manifest.nix` follows placement; it does not define it.

- `lib/ext/<unit>/` owns units that follow upstream: unpatched sources, pinned
  versions or release tags, and either a package-local updater or a source kind
  the generic reporter reads (`github-tags`, `github-branch`, `gitlab-tags`,
  `registry-tags`). No repo-owned patch, hand-maintained lock, or bespoke build
  logic is expected to accumulate here. A lock the unit's `update.sh`
  regenerates from upstream release metadata, together with `sources.nix`, is
  pin data rather than repo ownership (`lib/ext/mcpvault/runtime/`). Building
  against another locked package set, such as `unstable` for a dependency major
  that upstream requires, is also not a patch (`lib/ext/gimp-mcp`). This
  source-owner subtree is the exception to `lib/`'s repository-composition role.
- `pkgs/ext/<unit>/` owns units the repository manages itself: patches,
  hand-maintained dependency closures, repo-owned build or test logic, or
  repo-owned code. These are registered in `pkgs/manifest.nix` because the
  repository owns their shape and review cycle.
- A unit may be promoted from `lib/ext/` to `pkgs/ext/` once it needs a
  repo-owned patch or lock, and moved back if that ownership goes away.
- Agent-facing tooling that follows upstream (MCP servers, browser and desktop
  drivers, agent workspaces) is grouped in `lib/overlays/agent-tools.nix`; other
  upstream-following units belong in the shared overlay block, and repo-managed
  agent tooling stays manifest-registered.
- Do not collapse the two roots. Their consumer boundary is intentional; the
  source convention spans both.

## Consumer-local dependencies

A dependency with exactly one consumer is built inside that consumer's unit and
reached through its `passthru`, not exposed as its own package or overlay
attribute. `pkgs/ext/z-push` builds AWL (a PHP include-path library used only by
its CalDAV backend) from a second `sources.nix` record next to the z-push one,
exposes it as `pkgs.z-push.awl`, and the `activesync` module defaults
`awlPackage` to `config.services.activesync.package.awl` so it follows the
selected Z-Push package. The generic reporter covers both records because it
reads every entry in the file. Promote the dependency to its own unit when a
second consumer appears.

## Unit convention

An external unit may contain:

```text
<unit>/
  default.nix
  sources.nix
  update.sh
```

Participation follows the files present in the unit directory:

| `sources.nix` | Executable `update.sh` | Behavior          |
| ------------- | ---------------------- | ----------------- |
| present       | present                | report and update |
| present       | absent                 | report only       |
| absent        | absent                 | ignored           |
| absent        | present                | invalid           |

The convention itself is the discovery mechanism. Do not add a central package
manifest or hard-coded report catalog.

## Source records

`sources.nix` is the canonical source index for its unit. It evaluates to an
attribute set keyed by package name, including single-package units. Each entry
contains a primary `kind`, current `version` or revision, upstream identity, and
all fixed-output or dependency hashes needed by the package.

Keep `sources.nix` as literal, evaluation-safe Nix data:

- no fetchers or derivations
- no network access or import-from-derivation
- no package build logic
- explicit resolved revisions, digests, and hashes

Attach nested records for additional artifacts such as OCI images or platform
release archives. `kind` describes the primary upstream used for reporting;
package-local updaters remain free to use the specialized mechanism required by
the unit.

`default.nix` imports its sibling `sources.nix` and owns only packaging and
runtime behavior. Version updates must not regenerate `default.nix`.

## Reporting and updates

`nix run .#update -- --report` and `./scripts/update.sh --report` use the same
engine. It discovers `sources.nix` one directory below each external root in
`lib/update-policy.nix`. `lib/update-images.nix` supplies the repository's image
inventory. Keep package selectors and upstream versions with each unit.

Bash updaters delegate to AZ’s packaged unit runner. The suite supplies
`AB_UPDATE_UNIT`; standalone updaters run `.#update.unit` from their own
checkout. The runner loads shared report and staging helpers; `update_requires`
lists only extra tools. GNOME's named recipes and Pi's package directories use
the same staged build helper and locked Nixpkgs.

- Units with an executable updater delegate reports and updates to that script.
- For units without an updater, AZ runs its packaged `helper.py report-sources`.
  This read-only reporter dispatches by source kind and never synchronizes child
  refs.
- A non-executable `update.sh` is rejected rather than silently treated as
  report-only.

Every package-local updater supports `--report`, `--force`, and `--color=WHEN`.
Suite updaters may add `--package`; single-package updaters may add `--version`.
Normally an updater replaces only its sibling `sources.nix`. Skip expensive
prefetch work for current versions, format generated Nix, and use a
repository-local temporary path on the destination filesystem for atomic file
replacement. When the unit also owns a generated runtime manifest and lock,
build the staged set first. MCPVault installs the manifest and lock before
`sources.nix`; these are individual renames, not one transaction. The package
rejects a locked app version that disagrees with `sources.nix`.

For checkout self-references in embedded Nix, use
`az.lib.repo.flake.self { repoRoot = repoRoot; }`. File-based updaters get `az`
from Pvl’s `lib/inputs.nix` (see `lib/ext/tailscale/update.nix`). The helper
uses the Git fetcher so ignored linked worktrees are never walked; the
`self-reference-fetcher` step in `scripts/lint.sh` enforces this across `*.nix`
and `*.sh`. See
`.agents/docs/notes/tooling/ai-nix-evaluation-source-refs-2026-05.md`.

## Registry lookups and report failures

Standard Registry V2 image tag discovery uses an anonymous, challenge-driven
client. Request tags without credentials first; on HTTP 401 select the Bearer
challenge, validate its absolute HTTPS realm, preserve realm query parameters,
pass the advertised service and scopes, and retry tags once with the returned
`token` or `access_token`. Authentication schemes and parameter names are case
insensitive; quoted commas and repeated headers must remain intact. Docker Hub
uses its canonical endpoint alias. Quay and GitHub release discovery retain
their explicit adapters.

The shared client does not read credential stores. Unsupported authentication,
invalid realms, missing tokens, token-service failures, and failed authenticated
retries remain failed checks. Keep HTTP failures attributable to the endpoint
and operation, distinguish opening a request from reading its body, and state
the configured socket timeout. Rendered request URLs omit credentials, queries,
and fragments.

Image reporting deduplicates checks by full image reference. Its final failure
summary lists every failed reference, error, and affected stack/host/Compose/
instance context deterministically. An incomplete image report exits nonzero;
image updates stop before planning or writing pins if any check fails. This gate
covers image pins: earlier phases of the outer update command may already have
written their own dependency updates. Successful lookups and displayed update
arrows do not authorize application upgrades or database migrations.

### Inline image update holds

Structured Nix Compose sources may attach a review boundary directly to an image
declaration:

```nix
image = {
  ref = "docker.io/example/database:1.2.3";
  hold = "The next release requires a separate persisted-data migration.";
};
```

An ordinary image string remains automatically updateable. The structured form
contains exactly one current `ref` and, while held, one non-empty `hold` reason;
it does not duplicate a current version, predict a target, or require a central
policy catalog. The Podman Compose module renders only `ref` into Compose and
exposes the hold as evaluated updater metadata. Removing `hold` re-enables
automatic updates without moving the reference.

The image updater still checks and reports the newest comparable tag for a held
image, appends the reason to that occurrence, and excludes it from edit
planning. Holds are per declaration, so another service may update the same
registry reference independently. Conflicting held and automatic uses of one
owning declaration are an error rather than a policy bypass.

Use a hold when an image transition is coupled to package-owned artifacts,
compatibility work, or an explicit state migration. Remove the hold only when
that boundary has been reviewed; do not add registry-wide exceptions or hide a
pin from discovery.

The outer report command retains failures from serial and parallel package
updaters, generic source reporters, flake metadata, and image reporting. Its
final stderr footer names each failed job and exit status; a later successful
section cannot clear an earlier failure. Preserve source ownership, existing
upgrade tracks, and atomic replacement independently of registry authentication
and diagnostics.

## Validation

- Evaluate every `sources.nix` directly with `nix eval --json --file`.
- Build or evaluate affected package consumers after source extraction changes.
- Test all four discovery states, generic report kinds, lookup failures, and
  same-version no-op behavior.
- Run `scripts/update.sh --report --only-ext` and
  `scripts/update.sh --report --only-pkgs-ext` after changing discovery or
  report behavior.

## Source of truth files

- `lib/ext/*/sources.nix`
- `lib/ext/*/update.sh`
- `pkgs/ext/*/sources.nix`
- `pkgs/ext/*/update.sh`
- `scripts/update.sh` (checkout launcher) and `lib/project.nix` (task binding)
- AZ’s
  [`lib/repo/update/`](https://github.com/abird-ai/az/tree/main/lib/repo/update)
  (engine and tests)
- `lib/update-policy.nix` and `lib/update-images.nix` (repository policy)
