# `pvl-x2` unsigned build copy-back

- On November 27, `pvl-l5` built
  `aq6k9l6qf2bybwqw77j23dhz5pkj5ssb-home-manager-path` at 15:44:34 +0800. The
  exact derivation log
  (`q1vhl4zv0wyjrz1gb51rh19dk7pzxjj7-home-manager-path.drv`) remains on
  `pvl-l5`. The path on `pvl-x2` has the same timestamp, no signature, and
  `ultimate = false`. Nix preserves the source timestamp on import, so it is not
  the copy time.
- The path belongs to `pvl-x2` generation 1003, activated November 27. Its
  metadata and the trusted `nixbot` store connection from `pvl-l5` before
  activation match fleet's local-build deploy path:
  `nix copy --no-check-sigs --to ssh-ng://…`. Nix's importer preserves existing
  signatures; it does not sign imported paths with the destination's build key.
- On December 3, the new `pvl-x2` system built and was signed locally, but
  reused that unsigned dependency. Its original copy was no longer present on
  `pvl-l5`. Build-only copy-back over SSH checks each missing path, not just the
  system root, so both runs failed. See
  `commands/remote-build-copy-closure-local-pvl-x2.stderr.log` in the retained
  diagnostics.
- Harmonia signs the cache response separately. Recursive signature verification
  succeeded for the exact December 3 closure at `http://pvl-x2:5000`; importing
  from that cache preserves signature checks.

## Recovery

- In run `a62e0d7180ea47dfaf2fcf6d97ac7d8f`, the remote build succeeded. SSH
  copy-back rejected
  `ivfpi0sznx5gxbvd13j12fifffqbglsc-podman-compose-pvl-paperless-compose_yml`.
  The configured cache served that dependency and the exact `hv5lm3ki…` system
  root with trusted `pvl-1` signatures. Copying the closure from the cache and
  verifying it locally succeeded; no rebuild or activation was needed.
- Native build-only copy-back still tries SSH first. Only a final Nix
  missing-trusted-signature error for a canonical store path triggers one copy
  of the same root from the configured signed cache. Newly copied paths must
  satisfy the operator store's existing Nix trust policy. The final offline
  check confirms local closure presence; it does not re-attest paths already
  present. Deployment is unchanged.
