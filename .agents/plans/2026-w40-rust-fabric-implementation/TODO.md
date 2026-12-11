# Rust foundation

Owner: @pvl

## Prior work

The October 13 manager checkpoint landed at `a63ce442d`. Both six-case manager
matrices and the scoped mirror-identity checks passed at the recorded revisions.
Independent byte determinism is an optional failure, not a required gate. See
[retained record](qualification-cutoff.md).

## Uncommitted

- [!] Parked pending owner review. Restoring the plan neither resumes it nor
  authorizes live execution.

## Tests and verification

- [ ] Original G1–G11 package-wide qualification, including all-package checks
      and the 24-member cost/union curve, platform coverage and payback.
      Selected manager tests and x86-64 constructor evaluations do not establish
      those gates.
- [ ] Vendor/source policy on the publication line: the generic route declines
      the later `Cargo.lock.nix` input; the earlier VM pins do not qualify it.
      Broad adoption remains separately gated.
