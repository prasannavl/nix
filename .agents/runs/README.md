# Agent runs

Use ignored `.cache/runs/<session>/` for transient coordination, diagnostics and
run output. Keep durable conclusions with their source or owning plan. Clear
disposable scratch after checking ownership and inactivity. Preserve existing
operational inputs until their owners retire them.

Use `<primary>/.cache/locks/` for cross-agent filesystem locks, shared by all
linked checkouts. Resolve the primary from the parent of
`git rev-parse --path-format=absolute --git-common-dir`. Do not use a
checkout-local lock for repository-wide coordination.

While older checkouts still use an existing primary lock under
`<primary>/.agents/runs/locks/`, acquire that lock first, then the matching
cache lock. Keep both until the operation finishes. Create new locks only in the
cache.
