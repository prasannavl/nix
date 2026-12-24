# Pvl deployment

## First AZ transition

- Pvl pins AZ in `flake.lock`. Qualify the source on a clean client and the
  controller independently of substitution. The private pin is not permission to
  distribute AZ or to expose credentials to a PR.
- Do not publish this candidate to trigger deployment. The predecessor's
  workflow can run the entire inventory on push. Exclude CI, scheduled runs,
  boot sync and other writers before maintenance. Select one host explicitly.
- All seven deployed systems have the complete schema-3 predecessor. AZ
  registers `serviceMoves` and keeps `/var/lib/abird-host-agent` and its backup
  root explicitly bound. Do not synthesize a fresh state directory.
- Check both dispatcher names, bindings, old unit families, running, booted and
  persistent generations, `/sbin/init`, independent console access, storage
  ownership and rollback. A legacy dispatcher is not the current AZ dispatcher.
  Active retired units veto the switch. Do not override a rejection, use
  bootstrap as a fallback or clear holds, jobs or lock files.
- A generation marked `UNCOMMITTED-CONTROLLER-GENERATION` is for local tests
  only. Rebuild from a signed commit and verify the installed revision.
- A cold transition requires separate maintenance approval, original software
  and state retained together, a rehearsed reverse boot, exclusion through
  reboot and verification of health before reopening submissions. A change of
  profile alone does not select an Incus LXC boot.
- `pvl-vlab` runs nested `pvl-vk`; parent downtime affects it. `pvl-vlab-1`
  manages `pvl-vk-1` in X2's delegated project. Inspect the guest stop unit, not
  just the server location: Vlab-1’s `ExecStop` calls `stop-instance` for VK-1.
  Do not treat approval for a parent as approval to stop its guests. Keep X2 and
  the Abird underlay out of the rollout.

## Retained state

- `hosts/default.nix` binds only installed machines to their existing agent
  directory. New machines take AZ’s defaults. Never create a parallel
  `/var/lib/az/agent` or change the backup root as part of a software switch.
  Recheck the actual mount, ownership, holds, jobs, locks, grants, receipts,
  backups and private build stores under exclusion. Preserve the lock inodes.
- Use the configured system agent, not the unbound package. Verify status v3,
  exact revision, resource IDs, deferrals and holds. Keep Nixbot’s
  `/var/lib/nixbot/activation-results` separate and intact.
- The Nixbot mirror is not an AZ workflow journal. Check controller
  `/var/lib/nixbot/abird-host-manager`, standalone
  `$XDG_STATE_HOME/abird-host-manager` (default base `~/.local/state`),
  `.agents/runs/NAME/host-manager` in each checkout, and fleet-owned and capture
  roots independently. Standalone state can belong to another repo. The active
  list excludes archives, child records and publication recovery.
- Preserve predecessor records with their original release. AZ refuses implicit
  legacy peers. Never move old jobs into a new queue, merge archives, rewrite
  accepted paths or bypass a conflict with a fresh journal. Check common Git
  publication locks, host markers and Incus ownership separately. Follow the
  locked AZ release’s `pkgs/az-cli/docs/state-cutover.md`.
- Incus instance snapshots alone miss custom volumes. Qualify a paired restore
  of the root and `/var/lib` with no external networking, production volumes or
  delegated credentials attached. Keep competing boot and deploy routes excluded
  until the live health checks pass.

## Goal

Reconstruct a secure deployment system where CI enters CI host using a
forced-command key, while regular `nixbot` SSH key behavior remains normal.

## High-Level Model

- CI -> CI host forced command -> build derivations -> deploy targets.
- Script tries `nixbot@target` first, then bootstrap fallback if needed.

## Security Invariants

- All hosts are on Tailscale.
- CI should have only:
  - Tailscale auth credential scoped to CI host reachability.
  - CI host ingress SSH key (forced-command only).
- CI host ingress key must only run the packaged `nixbot` command from the
  locked AZ package.
- Regular `nixbot` SSH access is sourced from `users/userdata.nix`
  `nixbot.sshKeys` and installed through `services.nixbot.user.authorizedKeys`.
- CI host stores private deploy key at `/var/lib/nixbot/.ssh/id_ed25519` (from
  `data/secrets/globals/nixbot/nixbot.key.age`).
- Activation-time agenix decrypt uses machine identity
  `/var/lib/nixbot/.age/identity` (host specific), not the deploy SSH key.

## Bootstrap Definition

Bootstrap passes when:

1. `nixbot@host` ingress/fallback checks can be executed.
2. bootstrap key/decrypt material is available at expected paths.

If bootstrap fails, fallback uses configured bootstrap user/key path.

## Source Of Truth Files

- `nixbot`
- `hosts/nixbot.nix`
- `inputs.az.nixosModules.nixbot` and the locked `nixbot` package
- `hosts/common/all.nix`
- `hosts/common/ci.nix`

## CI host Module Requirements (`hosts/common/ci.nix`)

- Define `services.nixbot.repos.<name>` for each repo the host should accept CI
  forced-command ingress for.
- Keep ordinary `nixbot` login/deploy keys in `users/userdata.nix`
  `nixbot.sshKeys`; `hosts/common/all.nix` installs them through
  `services.nixbot.user.authorizedKeys`.
- Let the module generate forced-command wrappers that export `NIXBOT_REPO_URL`
  and `NIXBOT_REPO_PATH` before running the packaged binary.
- Ensure dependencies exist on CI host:
  - `age`, `jq`
- Ensure runtime SSH dir/permissions exist.
- Keep CI host deploy keys managed via `age.secrets.*` paths under
  `/var/lib/nixbot/.ssh`.

## Deploy Mapping (`hosts/nixbot.nix`)

Defaults:

- `user = "nixbot"`
- `key = "data/secrets/globals/nixbot/nixbot.key.age"`

Optional per-host:

- `operatorUser`, `operatorKey`, `bootstrapKey`, `knownHosts`
- `ageIdentityKey` (host machine age identity secret for activation-time
  decrypt)

Defaults may also include:

- `operatorUser`
- `operatorKey`
- `bootstrapKey`

## Selection Contract

- `--group=<name>` selects a workflow scope and base host set for group hooks,
  Terraform projects, and integrated checks.
- `--host=<name>` selects one exact host. It is mutually exclusive with
  `--hosts` and does not accept `all`, groups, globs, lists, or exclusions.
- `--hosts` filters the selected group scope, or the full inventory without a
  group. Use it for lists, globs, `all`, and exclusions.
- This repository declares no `defaultGroup` or `defaultHosts`, so omitting all
  selectors retains the shared all-inventory fallback.

## Runtime Behavior Notes

- Bootstrap-check success does not guarantee generic shell access.
- If bootstrap key preparation restores normal `nixbot@host` access, deploy must
  promote back to the primary route before `nixos-rebuild`.
- Only a genuine bootstrap-check success without normal shell access should keep
  `nixos-rebuild` on the bootstrap user route.
- Script caches bootstrap readiness within one run.
- Script keeps per-host prepared deploy state in `PREP_*`, but host phases
  should materialize that state through the helper readers instead of accessing
  globals ad hoc.
- Bootstrap injection uses the configured operator identity to install key
  material to `/var/lib/nixbot/.ssh/id_ed25519` on the target.
- When replacing `/var/lib/nixbot/.ssh/id_ed25519`, bootstrap preserves the
  previous key at `/var/lib/nixbot/.ssh/id_ed25519_legacy`.
- On CI host, that path is also the deploy identity used for downstream host
  SSH; during rotation, use legacy key overrides until legacy hosts trust the
  new key.
- CI host nixbot SSH client should attempt both identities (`id_ed25519`, then
  `id_ed25519_legacy`) during overlap windows.
- Host age identity injection installs machine key material to
  `/var/lib/nixbot/.age/identity` before `nixos-rebuild` activation.

## Effective Deploy Sequence

1. Build host system closure.
2. Resolve bootstrap/primary SSH path, reset any stale prepared context, and
   prepare the deploy context.
3. Ensure target has deploy bootstrap key when needed
   (`/var/lib/nixbot/.ssh/id_ed25519`).
4. Inject host machine age identity from `hosts.<node>.ageIdentityKey` to
   `/var/lib/nixbot/.age/identity`.
5. Run `nixos-rebuild` on target.
6. agenix decrypts with
   `age.identityPaths = [ "/var/lib/nixbot/.age/identity" ]`.

## Script Structure Guidance

- Keep top-level flow phase-oriented:
  - parse args
  - optional `--ci-trigger`
  - optional TF phase
  - host orchestration
- Keep SSH option assembly centralized in helpers so primary and bootstrap paths
  share the same `known_hosts` and identity wiring rules.

## Machine Age Identity Rotation Policy

- Default: single-step replacement, no legacy overlap.
- Why: machine key is always injected just before activation.
- Overlap mode is optional and only needed for partial/out-of-band activations:
  - temporarily include both identities in `age.identityPaths`
  - encrypt host secrets to both recipients
  - remove legacy after migration.

## Validation Commands

- Forced-command help:
  - `ssh -i <ci-host-key> nixbot@<ci-host> -- --host <host> --help`
- Bootstrap check:
  - `ssh -i <ci-host-key> nixbot@<ci-host> -- check-bootstrap --host <host> --sha <commit> --config /var/lib/nixbot/nix/hosts/nixbot.nix`
- Local orchestrator:
  - `NIXBOT_CI_SSH_KEY_PATH=<...> nixbot deploy --host=<host> --force`

## Known Failure Signatures

- `Deploy config not found: hosts/nixbot.nix`
  - stale script path or missing explicit `--sha`/`--config` for forced-command
    call.
- `jq: command not found`
  - missing `jq` on CI host.
- `unknown option -- -`
  - missing `ssh ... -- <target> ...` separator.
