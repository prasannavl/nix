# Repository update task

Reusable source-maintenance engine for flake inputs, external source units and
image pins. It belongs to `ab-repo`, not the runtime or an application package.

The repository enables the task by supplying:

```nix
tasks.update = {
  policy = import ./update-policy.nix;
  imageQuery = ./update-images.nix;
};
```

`ab.repo.tasks.update` is the executable derivation; `ab.repo.tasks.apps.update`
is the flake app. The task is absent when no update binding is configured.

## Policy

`policy` is a plain Nix attribute set. Define it inline or import it. Use
strings for paths relative to the target checkout (e.g. `"lib/ext"`, not
`./lib/ext`). The task serializes the value to a store file for Bash and Python.
There is no runtime policy evaluation and no repository JSON file to maintain.

The three sections are:

- `sourceRoots.external`, `sourceRoots.packages`: checkout-relative source unit
  directories, selected by the existing `--only-ext` and `--only-pkgs-ext`
  options.
- `childFlakes.root`, `childFlakes.binder`, `childFlakes.inputs`: package root,
  canonical child-composition binder and rules for root input URLs. Each input
  rule may declare a GitHub repository and original-ref pattern with a
  diagnostic description. `required` controls whether the input must be declared
  in each child; all configured inputs must exist in the root lock. Optional
  `opaquePackageChildren` lists directory basenames that belong to package data
  rather than the wrapper-discovery tree. These children are pruned only at
  package boundaries; other directory aliases and symlink flake files are still
  rejected.
- `images.sharedRoot` (optional), `releaseTags`, `evenMinorStable`, and
  `sameMajor`: tracked shared Compose source root and explicit image-version
  policy. The image query is a separate Nix function over `nixosConfigurations`,
  returning the source locations, rendered declarations, ownership and holds
  required by the updater.

The installed task uses its bound policy and query even when `--repo PATH`
selects another checkout. `scripts/update.sh` runs its own checkout's `.#update`
app; neither launcher infers policy from the target directory.

```bash
nix run .#update -- --report                    # report versions; no writes
nix run .#update -- --only-images --dry-run     # also validate candidate edits
nix run .#update -- --only-images               # apply image edits
```

Package-local scripts source `lib.sh` and supply their checkout root to
`update_runtime_shell`. They own upstream-specific release resolution and source
records. Candidate dependency builds use the canonical package recipe and the
staged pin data. Dependency-hash probes accept only a single fixed-output
mismatch against the known placeholder hash.

The task validates the checkout, explicit policy, selected groups and source
units before starting a write phase. Flake updates preflight child wrapper
synchronization and complete lock discovery before updating the root lock.
Child-wrapper and lock discovery share the same traversal and explicit package
boundaries. Opaque package data, lock-only directories, nested checkouts and
Git-ignored scratch trees are not update targets. Each selected phase runs from
the target checkout, and report concurrency shares one configured job budget.

Child-ref and image-pin replacements share `source_files.py`: validate original
contents (including exact LF/CRLF line endings), stage beside the destination,
preserve permissions, recheck before replacement, and roll back completed
replacements on failure without overwriting a subsequently changed file. This is
best-effort batch recovery, not a transaction across all update phases or a lock
against non-cooperative writers.

Image planning resolves the actual source spans once per pin and owning source
set. Holds protect overlapping edits, including shared tag constants used by
different images and deployments. An unresolved hold blocks automatic edits in
its potentially affected local source files. Distinct literal Compose service
pins remain independently updateable. Shared source defaults cannot override a
deployment's hold.

## Verification

The component tests run offline with fixture policy and a synthetic repository.
Repository-specific tests validate the actual repository binding. No live
upstream refresh is required for either suite.
