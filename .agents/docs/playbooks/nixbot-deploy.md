# Pvl deployment

## Routine operator deploy

Use the native operator path from a clean checkout with private AZ access.
Select the normal host names. Supply a private, verified host-key overlay for
the inventory routes. An explicit overlay replaces the sibling override,
including any local X2 address. For direct operators, `--route=auto` uses local
`config.route` or the inventory default. The explicit `--route=default` below
selects inventory defaults even with a named route preference.

The post-handoff pin tracks AZ `main`. A post-switch bootloader refresh still
runs admission and requires the target, running system and persistent profile to
match. Do not use `boot` to defer a projection change.

```bash
args=(--config=hosts/nixbot.nix
  --config-override="${XDG_CONFIG_HOME:-$HOME/.config}/abird/az/pvl-known-hosts.nix"
  --hosts=all --strategy=nix --build-host=local --route=default
  --build-jobs=1 --build-plan-jobs=1 --deploy-jobs=1 --verify-jobs=1)
nix run .#az -- fleet plan "${args[@]}"
# Only after reviewing the host selection and maintenance window:
nix run .#az -- fleet deploy "${args[@]}"
```

Plan checks ownership, not exact generation admission. A dry deploy still
builds. Do not use the Bash caller for bound activation at this pin. The X2
Nixbot account cannot read the private AZ source. Publishing Pvl does not grant
that access. Keep CI paused; do not publish AZ or forward operator credentials
to the controller.

`hosts/nixbot.nix` selects `master` for projection publication. This does not
enable a controller, authorize a push or change the revision selected for an
ordinary fleet deploy.

With an explicit host, `az service` accepts `prism-rocm` on A1, L5 and X2,
`prism-nvidia` on A1 and L5, and `pdf` on X2. Managed tunnels expose the
planner's aliases, including `tunnel-<id>`. These selectors resolve to the
existing resources; they do not create units or rename agent state.

## First AZ transition

One signed release, one maintenance window, one cold boot per pilot. No
intermediate rename, controller upgrade, workflow import or state relocation.
Existing schema-3 placement permits direct registration of `serviceMoves`; it
does **not** permit a live switch from the legacy dispatcher.

The two pilots completed on `9edc147bb`. The one-use legacy comparison
(`scripts/ops/az-pilots.py` at `2c76b89c2`) is retired. It assumed the original
state layout and is not a test for a subsequent state cutover. The following
records the cold handoff and recovery constraints; do not replay the bridge.

1. **Prepare once, before downtime.** Pause the production workflow with
   approval and verify the queue is empty. Exclude other deployments, scheduled
   work, boot sync and X2 parent reconciliation. Recheck the installed
   deployment account, mounts, private stores and pending effects. Verify
   independent console and pinned SSH. Pre-stage missing paths only; compare all
   registered hashes, references and sizes. Keep both systems rooted. Rehearse
   paired recovery as below.
2. **One pair at a time.** First `pvl-vlab` and nested `pvl-vk`. Then
   `pvl-vlab-1` and X2 project `pvl`'s `pvl-vk-1` (the parent's stop unit stops
   it remotely). Exclude ingress and automatic starts across reboot. Drain
   workers under their original owner. Stop only idle retired triggers. Verify
   no competing locks, queued jobs or sessions. Stop cleanly and retain matched
   root and state snapshots. Use the approved offline boot procedure: verify the
   stopped guest's `/sbin/init` selection before boot. A profile change alone is
   insufficient. Never override live rejection.
3. **Accept before advancing.** Compare booted, current, profile and init
   against the same signed system; check both watchers, fresh readiness, agent
   state, SSH, networking, guest identity and service health. Verify the tunnel
   on Vlab. Restore the original guest protections and access. If uncertain,
   keep writers excluded. Review any new effects before a cold reversal with
   matching software and state. No profile-only rollback.

Keep the old all-host workflow out of service while generations are mixed.
Qualify source access separately from substitution before landing or resuming
CI. Never expose private AZ credentials to an untrusted job. The Vlab procedure
does not deploy the VK systems, X2 or the Abird underlay.

### Pilot recovery on X2

- In project `default`, each pilot and its same-named custom volume in pool
  `default` have a stopped `pre-az-9edc147bb` snapshot. Retain both. These are
  local recovery points, not independent backups. Vlab's volume includes the
  nested VK. The delegated VK-1 is separate; never attach delegation credentials
  to a rehearsal.
- Recovery requires approval and review of writes since the snapshots. Hold the
  X2 deployment lock, verify the pilot UUID and sole state attachment, exclude
  starts and stop the pair cleanly. Restore root and volume together. Read back
  the stopped `/sbin/init` symlink with `incus query --raw` on
  `/1.0/instances/NAME/files?path=/sbin/init`. Check the exact predecessor
  before releasing start protection for the controlled boot.
- Snapshots include start/delete protection, a staging GC link and temporary SSH
  conditions in `/etc/systemd/system.control/{sshd,sshd-unix-local}.socket.d/`
  (`90-pvl-az-9edc147bb.conf`). Use the X2 console. Verify the original agent
  and guest before removing only those conditions, reloading systemd and
  starting both sockets. Restore the original protections and verify pinned SSH.
  Release the staging link only after verifying the required software roots.

### VK guest window

- Hold both X2's and the owning Vlab's deployment locks. Verify the controller
  unit is idle, exclude starts and SSH, then stop only the selected VK. Apply
  the same selector, state and recovery checks as above. Accept VK before VK-1.
- **VK:** on Vlab's nested Incus, project and pool `default`, retain the
  `pre-az-9edc147bb` snapshots of the `pvl-vk` instance and custom volume. The
  older Vlab state snapshot predates the VK cutover; restoring it also rewinds
  VK.
- **VK-1:** X2 project `pvl` prohibits snapshots. In pool `pvl` retain the
  stopped `pvl-vk-1-pre-az-9edc147bb` instance and its same-named custom volume
  together. This recovery copy has no profiles, NIC or controller claim;
  autostart and guest API are off, start/delete protection on. Do not start it
  or attach the live volume. For approved recovery, restore both to a fresh
  isolated pair and verify the old selector, state and ownership before planning
  a single-writer handoff. Do not relax project policy.
- Verify guest UUID and controller tags, Home Manager, user services and pinned
  SSH. Wait for the declared IPv6 lease on VK-1 as well as IPv4; systemd can
  reach `running` before DHCPv6 completes.

### A1 workstation

**Access.** Use the signed Pvl AZ CLI and `hosts/nixbot.nix`. Set
`AZ_CONFIG_OVERRIDE` to a private Nix overlay containing only
`hosts.pvl-a1.knownHosts` with the previously verified public SSH host entry.
The inventory otherwise uses first-contact trust. Confirm `host show` resolves
`nixbot@pvl-a1` with strict checking. From the Pvl checkout:

```sh
set -eu
: "${AZ_CONFIG_OVERRIDE:?set the verified host-key overlay first}"
export AZ_CONFIG_OVERRIDE
az --config "$PWD/hosts/nixbot.nix" --json host show pvl-a1 |
  jq -e '.user=="nixbot" and .address=="pvl-a1" and .operator_user==null
    and .operator_identity_file==null and .host_key_check==null
    and .known_hosts_file!=null' >/dev/null
az --config "$PWD/hosts/nixbot.nix" host exec pvl-a1 -- bash -ec '
  test "$(hostname -s)" = pvl-a1
  test "$(id -un)" = nixbot
  sudo -n true
  readlink -e /run/booted-system /run/current-system /nix/var/nix/profiles/system
'
```

AZ resolves the declared deployment identity. Bare SSH and desktop sudo do not
test it. No key extraction, forwarding, bootstrap or controller deployment.

**Completed: 1218 → 1219 → 1220, signed `9c158edc1`.** 1218's legacy dispatcher
could not read the AZ-only registry. The bridge was for that exact predecessor.
Do not replay it on 1220, deploy `46f76cf71` directly or bypass a refusal.

1. **Prepare.** Verify the full signed Pvl revision and AZ pin `e625dbb49`. At
   that revision, `hosts/pvl-a1/handoff.nix` pinned 1218 and the exact bridge
   for retirement. Recheck both closures after GC, SSH, sudo, lock identities,
   placement, resources and idle private state. Stage and verify both systems
   before retiring any trigger.
2. **Fence through verification.** Exclude CI, deployments, submissions, new
   logins and user-manager starts. Check both deployment and switch locks. Keep
   the Nixbot session open. Confirm all logind managers and their buses are up
   before retiring the gate: Nixbot starts inactive managers. Confirm the old
   waiters completed and no work is pending. Stop only the idle legacy jobs and
   desired-state paths, then the holds service. Never synthesize readiness. If
   still on 1218 after a refusal, restore and verify its gate and watchers
   before reopening.
3. **Deploy twice, verify each.** Use a clean disposable clone of the signed
   release. Isolate runtime and cleanup from the real checkout; never supply
   `NIXBOT_REPO_WORKTREE_ROOT`. Use the pinned overlay, full release SHA,
   `--host=pvl-a1 --require-hosts=pvl-a1 --build-host=local --route=default` and
   `--strategy=nix --goal=switch --no-rollback`. First use `678ab4ad0`'s Bash
   Nixbot with `--nix-config=pvl-a1-bridge` and no repo-script re-exec. Then use
   the signed native `az fleet plan` and `az fleet deploy` for `pvl-a1`. Check
   the exact system path, not just the shared revision. On uncertain results
   stop and reconcile.
4. **Accept.** Check current system, persistent profile and loader default.
   Booted stays on 1218 until a normal reboot. Verify both AZ paths, readiness,
   locks, status v3, ten resources, zero jobs, holds and deferrals. Check UID
   1000's `az-agent-missed-starts-1000.path`, Open WebUI, three automatic ROCm
   services, desktop, SSH and system health against baseline. Confirm the legacy
   view and health alias are gone after retirement. Remove the option from the
   following release.

**AZ Bash caller at `e625dbb49`.** The transient activation unit inherits
systemd's limited PATH. Missing `stat` can surface as "authority binding
changed" despite matching files. Reconcile markers, locks, running system,
profile and bindings before any new attempt. The signed native supervisor sets
`PATH=/run/current-system/sw/bin` and repeats admission under lock. Never
override a mismatch or modify the global manager environment.

### X2 and L5 live handoff

**Complete on `18b41bd24`.** X2 1016 → 1017 → 1018, then L5 250 → 251 → 252. No
reboot. No legacy files or commands in either final system. An empty
NixOS-managed `/etc/abird-host-agent` directory is not a registry. Do not replay
the bridge.

For the initial transition only, use the [A1 procedure](#a1-workstation) with
the signed release and the selected host's verified SSH key. Never reuse A1's
selector. Confirm the Nixbot plan contains **only** that physical host. At
`18b41bd24`, `hosts/agent-handoff.nix` pinned the running path for each bridge;
the normal hostname selected retirement. Rebuild and verify both paths at the
signed SHA. Stop on any drift.

- **X2 first (1016).** `pvl-x2-bridge` → `pvl-x2`. Allow for interruption of the
  tunnel and managed applications. Verify all ready targets, Harmonia and the
  Nixbot mirror. Repository refresh follows public master, not the local
  release. Keep CI paused; no AZ controller registration. Check Incus lifecycle
  triggers before switching. Compare guest identities, PIDs and health after
  each switch, including nested VK and delegated VK-1. Image refresh is not
  permission to restart or recreate guests.
- **L5 last (250).** `pvl-l5-bridge` → `pvl-l5`. Keep the Nixbot self-target
  lock and pinned SSH route. Verify independent access before switching. The
  temporary restart exceptions keep Pi Web and DSH Web sessions alive across
  PATH changes. Verify both executables and PIDs, the desktop and Open WebUI.
  Use absolute tool paths: existing processes retain the previous PATH.

The bridge outputs and L5 restart exceptions were removed after acceptance.
Allow for Pi Web and DSH Web restarts on the next L5 switch. Keep the installed
agent roots.

## Retained state

- **2026-12-25, excluding L5:** A1, X2, both Vlabs and both VKs passed AZ
  readiness and status checks on `8976be404` after removal of the empty
  `/etc/abird-host-agent` directories and A1's empty `/run/abird-host-agent`.
  Each live `/var/lib/abird-host-agent` still contains three empty locks and no
  payloads. The [pilot](#pilot-recovery-on-x2) and [VK](#vk-guest-window)
  recovery pairs cover whole guests, not just the agent.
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

### Changing the installed agent root

Use a separate signed maintenance release, not a routine `fleet deploy`. On
2026-12-25 all seven installed trees had eight directories and three empty
locks, with no backup payloads. The canonical projection preserved every
resource ID and had no desired operations. This is not a writer fence.

1. Remove `retainedAgent` from the selected modules in `hosts/default.nix` only
   for the cold transition. Compare manifests, including the change to
   `/var/lib/az/agent/backups`. Keep both exact system closures and selectors.
   Rehearse restore, forward and reverse admission against isolated state first.
2. Pause intake and exclude deploys, logins, boot and parent reconciliation.
   Drain both watchers and all submissions; check for open handles and waiters,
   not just locks. Stop if anything differs from the qualified empty layout. Use
   the paired guest recovery procedure above. Physical hosts require independent
   console, disk unlock and boot selection; L5 cannot be its own sole recovery
   path.
3. With the system offline, verify the actual mount (`/var/lib` on guests, `/`
   on physical hosts), root ownership and absent destination, including links.
   Move the intact tree on that filesystem under root-controlled `/var/lib/az`,
   preserving directory and lock identities. Never merge, copy across
   filesystems, symlink, or leave two defaults. Select the matching init.
4. Verify profile, booted and running generations, mounts, backup binding,
   original locks, fresh readiness, status v3, both watchers, user services,
   networking and application health before releasing writers. If verification
   fails, keep the fence, review new effects, and reverse state and selector
   together offline. Keep rollback media until the next ordinary switch passes.

### Controller and workstation recovery

- On 2026-12-25 X2’s managed refresh fast-forwarded the clean mirror to
  `2ab6f5291`. Private AZ still refused the controller reader. Leave CI paused;
  a mirror refresh is not a source-access test or a deployment.
- The enabled but failed A1 timezone daemon and L5 Serve oneshot were started on
  their existing generations. The timezone update succeeded; the proxy
  configuration was unchanged and HTTPS from A1 reached the authentication
  boundary. Verify the timer after a connectivity burst and Serve after a cold
  boot on the next release. No failed-state resets.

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
