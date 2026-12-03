# Tailscale updater backports

- Nixpkgs' Tailscale 1.104.7 recipe carried backports for upstream PRs #22160
  (empty SSH supplementary groups) and #21906 (Taildrive cache cleanup).
- The 1.106.3 tag includes both fixes. Drop only those two inherited patches at
  or above 1.106.3; retain them for older pins and keep unrelated patches.
- The vendor hash probe still uses the same package override as consumers.
  `scripts/update.sh --only-ext-tailscale` advanced the pin to 1.106.3 and
  skipped prefetch on the second run. The x86_64-linux package built and
  `tailscale version` reported 1.106.3 with Go 1.27.4.
- Updated `llm-agents` no longer declares `treefmt-nix`; the root override for
  `noctalia-qs` is still needed. The refreshed lock had already removed the
  `llm-agents` follow, so no additional lock change was needed.
- The same unstable refresh renamed Obsidian's `electron` argument to
  `electron_43`. Adapt the override without changing its Electron 45 runtime.
