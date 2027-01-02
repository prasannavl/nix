# Pvl deployment

## Routine operator deploy

Use native `az fleet` from a clean checkout of the reviewed Pvl revision. The
public `github:abird-ai/az` input does not change the controller’s Git or host
SSH routes. All seven handoffs are complete. Select normal host names, never
bridge outputs.

Use the inventory defaults. AZ discovers age identities to decrypt the declared
deploy key. With `knownHosts = null`, native fleet SSH accepts a new host key on
first contact and rejects changes within that run. No extra file is needed.

Use the AZ revision in `flake.lock`, not a floating `main`. For a cold OS
upgrade, pass `--goal=boot` to direct `fleet plan`, `fleet prepare` and
`fleet deploy` on the same source. This requires idle agent state, unchanged
resources and placement, no moves and empty desired states. Never use `boot` to
defer a projection change.

Prepare only acquires the candidate. A successful boot deployment updates the
persistent profile and physical bootloader without switching or rebooting. Check
the profile points to the candidate and `/run/current-system` still points to
its predecessor. Keep the host free of new jobs and deployments until reboot.
After reboot, verify the booted, running and persistent paths and service
health. If staging fails, inspect the profile and boot entry before rebooting.

```bash
: "${host:?select one exact inventory host}"
args=(--config=hosts/nixbot.nix --host="$host" --strategy=nix --build-host=local
  --build-jobs=1 --build-plan-jobs=1 --deploy-jobs=1 --verify-jobs=1)
nix run --no-write-lock-file .#az -- fleet plan "${args[@]}" --require-hosts="$host"
# Only with explicit approval for that host, revision and maintenance window:
# if [[ $host != pvl-l5 ]]; then args+=(--require-hosts="$host"); fi
# nix run --no-write-lock-file .#az -- fleet deploy "${args[@]}"
```

`--host` names the direct target. AZ can add parents and other dependencies.
`--require-hosts` checks inclusion after exclusions and skips, not exclusivity
or reachability. For `deploy` and `run`, only strict hosts may appear in
`--require-hosts`. Select optional L5 with `--host` or a fleet selection and
verify its result separately; exit zero does not prove L5 switched. Review the
full plan before prepare or deploy. Stop if it includes any host outside the
approved scope.

Plan checks ownership, not exact generation admission. A dry deploy still
builds. To stage without switching, use `fleet prepare` with the same arguments
and reviewed SHA. Require `acquired` for the selected host, not just exit zero:
an optional target can be unavailable. Prepare releases its GC lease on exit.
For a delayed switch, retain the exact target with a separate, verified GC root
on the host, not a system profile. Recheck admission at deploy time.

Keep the native host-local lock enabled, including when deploying A1 from A1.
The controller and self-target must share the same lock. Do not change its
permissions, replace it or use `--skip-global-lock` on a self-deploy.

Never change launchers to bypass a refusal. X2 has the patched Bash caller;
production CI remains separate from native operator deploys. L5 is optional in
inventory. Require independent access, explicit selection and a window for
possible Pi Web and DSH Web restarts.

`hosts/nixbot.nix` selects `master` for projection publication. This does not
enable a controller, authorize a push or change the revision selected for an
ordinary fleet deploy.

With an explicit host, `az service` accepts `prism-rocm` on A1, L5 and X2,
`prism-nvidia` on A1 and L5, and `pdf` on X2. Managed tunnels expose the
planner's aliases, including `tunnel-<id>`. These selectors resolve to the
existing resources; they do not create units or rename agent state.

## Production CI

Keep `nixbot.yaml` disabled. The workflow is manual on `master`, requires a host
selection and defaults to dry. There is no push trigger. Check the workflow
state and **all** non-completed runs before any approved window.

1. **Runner source.** After publication and approval, run `nix-deps.yaml` from
   `master` with `sha` set to the reviewed full Pvl commit. Require a successful
   `deps` job, not a skipped workflow. It checks the detached HEAD and runs both
   `.#lint` and `.#nixbot` dependency commands without changing the lock. No
   `prod` environment, Tailscale or controller key. This qualifies the shared
   runner dependencies, not the PR triggers or production transport.
2. **Controller source.** As `nixbot` on X2, verify a fresh checkout over the
   configured Git SSH route without forwarding. Separately prefetch the locked
   GitHub AZ revision with a clean home, empty store and no substitutes. Compare
   the NAR hash with `flake.lock`. Repeat on repin. Keep the managed mirror
   full: the runner’s depth-two checkout can lack history required by Nix in a
   linked controller worktree.
3. **Installed launcher.** CI normally uses X2's installed Bash Nixbot. The
   selected checkout supplies the configuration; CI does not request
   `--use-repo-script`. A consumer repin alone cannot fix the running caller. AZ
   `588a0f8` sets the system PATH in both transient deploy and rollback units so
   admission can find `stat`. X2 generation 1020 has this fix via `060ebd6`.
   After updates compare the installed key restrictions, forced command and
   package with the pinned outputs. Verify a matching binding and a real refusal
   in isolation. Do not change the manager’s global PATH.
4. **Approval.** Validate the forced command, SHA and host selection with
   isolated state first. Get explicit approval to enable `nixbot.yaml`, then
   separately to dispatch a one-host dry run. Start with `build` and verify the
   selected host, revision and system path. Even dry runs can need controller
   credentials for the configured builder; `deploy --dry` also resolves host
   identity material. A local builder test does not cover those routes. Review
   the result before any further dispatch. Dry runs do not test activation.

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

Do not restore the old all-host push trigger. The Vlab procedure does not deploy
the VK systems, X2 or the Abird underlay.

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

**Access.** Check the inventory's `nixbot@pvl-a1` route from the Pvl checkout:

```sh
nix run --no-write-lock-file .#az -- --config "$PWD/hosts/nixbot.nix" host exec pvl-a1 -- bash -ec '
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
   `NIXBOT_REPO_WORKTREE_ROOT`. Use the full release SHA,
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

The bridge outputs and L5 restart exceptions were removed from source after
acceptance. L5 generation 252 still has the exceptions, not the bridge view.

## L5 after generation 252

**Ordinary update complete.** L5 switched 252 → 253 on `b284e3774`. Running
system, profile and loader default matched 253. The subsequent reboot confirmed
253. Both web services restarted normally. Generation 253 uses AZ main without
252's bridge recognition or restart exceptions. Do not replay 251, stop AZ units
or delete recovery generations to remove compatibility.

Keep runtime paths short enough for SSH control sockets. Follow the
[routine locking procedure](#routine-operator-deploy) on A1.

1. **Prepare from A1.** Use a clean checkout of the reviewed signed Pvl commit
   and its locked CLI. Check the running and persistent paths against the last
   accepted system. Keep it available for recovery. Verify independent access,
   AC power, sleep exclusion and a window for both web sessions to disconnect.
   Keep CI paused and exclude other writers through acceptance.
2. **Recheck the target.** Verify the L5 `nixbot` login, sudo and loader
   default. Check configured status v3, the ten expected resources, jobs, holds,
   grants, deferrals, lock identities, activation records and current readiness
   under exclusion. Stop on drift or pending work. Keep `/var/lib/az/agent` and
   its `backups/` on `/`.
3. **Plan one host.** Set `host=pvl-l5` in the
   [operator procedure](#routine-operator-deploy). Require exactly L5 despite
   optional inventory policy. Verify the full SHA, system path, transferred
   closure and unchanged authority. Proceed with the native switch only on
   explicit approval. Do not substitute Bash or bypass admission.
4. **Accept.** Verify the completed activation receipt, current system, profile
   and loader entry against the candidate. Booted stays unchanged until a
   separate reboot. Check both watchers, the holds gate, fresh producer and user
   missed-starts path, unchanged locks, status and resources. Verify SSH,
   desktop, Pi Web, DSH Web, Serve HTTPS and Open WebUI. Check failed units
   against the baseline below.
5. **On failure.** Keep writers excluded. Check the supervisor, receipt, current
   system, profile, loader and new effects before any retry or separately
   approved recovery. A rejection before switch does not call for another
   deployment. Do not force a profile rollback.

**L5 relocation complete.** 254 → 255 (`789fd7a65`, old path) → 256
(`c3b394897`, `/var/lib/az/agent`). Running system, profile and loader default
matched 256; booted stayed 253. Both web services restarted and passed checks.
The fleet receipt belongs to 255. Keep 255 for
[idle reversal via `az agent relocate`](#changing-the-installed-agent-root). Do
not replay the fleet switch or boot into the old binding.

## Retained state

- **2026-12-25, excluding L5:** A1, X2, both Vlabs and both VKs passed AZ
  readiness and status checks on `8976be404` after removal of the empty
  `/etc/abird-host-agent` directories and A1's empty `/run/abird-host-agent`.
  Each `/var/lib/abird-host-agent` then contained three empty locks and no
  payloads. The [pilot](#pilot-recovery-on-x2) and [VK](#vk-guest-window)
  recovery pairs cover whole guests, not just the agent.
- **2027-01-01:** All seven hosts ran `a677c921f` with `/var/lib/az/agent`. No
  legacy state or runtime directories remained. Removed L5's last empty
  `/etc/abird-host-agent`; the agent watchers and holds gate stayed active.
- Never create a parallel agent root or change the backup root as part of a
  software switch. Recheck the actual mount, ownership, holds, jobs, locks,
  grants, receipts, backups and private build stores under exclusion. Preserve
  the lock inodes.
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

Use `az agent relocate` for an idle, same-filesystem move. A normal
`fleet deploy` or boot into the other generation is not a migration. See the
pinned AZ `pkgs/az-cli/docs/state-cutover.md`.

**A1 complete:** 1222 → 1223 (`bb4805edc`, AZ `19142fc`) → 1224 (`ad82eb8c1`).
The fleet receipt is for 1223. Local relocation selected 1224 and
`/var/lib/az/agent`. Do not replay the bridge or boot the old binding.

**X2 and four guests complete:** `ad82eb8c1` at the old path, then `789fd7a65`
via `az agent relocate`. X2 1022, Vlab 190, nested VK 187, Vlab-1 189 and
delegated VK-1 186. Guest UUIDs and PIDs unchanged. Verify X2's loader default
and each guest's `/sbin/init`, not just the profile.

After local relocation, `az fleet plan` can report `recovery=Blocked` for the
**previous** fleet attempt. Check that it completed successfully, its writer is
inactive and its requested path is the bridge. Verify the new system, profile,
boot selection and agent independently. Do not resume the old attempt. A fresh
plan still requires compatible ownership and exact admission.

Preview each switch. A changed system `PATH` can restart Pi Web even when its
package is unchanged. Run independently of Pi Web in an approved window. If the
client disconnects, check the independent service journal and live state before
considering another action.

1. Deploy the signed AZ update **with the existing binding** on the selected
   host. Check agent readiness, a settled deployment, matching current system
   and profile, and `/etc/az/agent/state-directory`. Retain this system for
   reversal.
2. In a second signed revision, change the binding only for approved hosts.
   Build each exact toplevel without activating it. Review service changes,
   resources, controller binding and the new backup root
   `/var/lib/az/agent/backups`. Keep submissions, competing deploys, direct
   writers, reboots and any parent reconciliation paused.
3. Require an absent destination, empty desired sets, no jobs or holds, and just
   the eight directories and three empty mutexes (`state.lock`,
   `jobs/jobs.lock`, `jobs/execution.lock`). Compare their identities before and
   after. Never delete records to qualify a host.
4. Build the operator CLI from the reviewed checkout with
   `cli=$(nix build --no-write-lock-file --no-link --print-out-paths .#az-cli)`.
   On the host run `sudo "$cli/bin/az" agent relocate "$next"` with the reviewed
   system path. AZ stops triggers, refuses active workers, renames the
   directory, switches and updates the boot selection. Verify the new profile,
   running system, boot default, backup root, readiness, status, watchers and
   service continuity. The booted system stays unchanged.
5. If admission fails, check the restored state and watchers. For partial
   activation inspect both paths, current system, profile and boot selection
   before any recovery. Reverse an idle completed move with the same command and
   the previous system. Never roll back just the profile or reboot into a
   mismatched binding. The prior fleet receipt belongs to the first switch.

### Controller and workstation recovery

- Check the managed mirror, installed caller and running configuration
  independently. The old private-source refusal is resolved; see
  [production CI](#production-ci) for the remaining gates.
- On L5 generation 252, `dsh-web-serve` can fail at boot with Tailscale in
  `NoState` even when the persistent proxy survives. `b9b3de1d0` adds a wait and
  retry. The oneshot and HTTPS passed on the live switch to 253 and the
  subsequent reboot. L5 has TPM2 enrolled for automatic LUKS unlock; the
  passphrase is a fallback, not a routine boot requirement. An empty
  `/etc/abird-host-agent` is not live state; inspect it separately from
  `/var/lib/abird-host-agent`.
- Verify A1's timezone timer after a connectivity burst. Do not reset failed
  states to claim health.

## Controller reference

CI uses a forced-command key. Regular `nixbot` SSH keys retain normal access.
This describes the controller contract, not approval to run it.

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

- `flake.nix` and `flake.lock` (AZ source)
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
- `--host=<name>` selects one direct target before dependency expansion. It is
  mutually exclusive with `--hosts` and does not accept `all`, groups, globs,
  lists, or exclusions.
- `--hosts` filters the selected group scope, or the full inventory without a
  group. Use it for lists, globs, `all`, and exclusions.
- This repository declares no `defaultGroup` or `defaultHosts`, so omitting all
  selectors retains the shared all-inventory fallback.

## Runtime Behavior Notes

- Bootstrap-check success does not guarantee generic shell access.
- If bootstrap key preparation restores normal `nixbot@host` access, deploy must
  promote back to the primary route before activation.
- Only a genuine bootstrap-check success without normal shell access should keep
  activation on the bootstrap user route.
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
  `/var/lib/nixbot/.age/identity` before activation.

## Effective Deploy Sequence

1. Build host system closure.
2. Resolve bootstrap/primary SSH path, reset any stale prepared context, and
   prepare the deploy context.
3. Ensure target has deploy bootstrap key when needed
   (`/var/lib/nixbot/.ssh/id_ed25519`).
4. Inject host machine age identity from `hosts.<node>.ageIdentityKey` to
   `/var/lib/nixbot/.age/identity`.
5. Run admission and the target system's `switch-to-configuration` under the
   activation supervisor.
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

Use an approved isolated controller and test inventory, never a real checkout or
user state as launcher scratch. `--dry` is not an isolation boundary.

Pin the test controller's host key in `known_hosts`. Check forced-command help
first, then bootstrap access for the test host at the reviewed commit. Do not
use a forced deployment as a connectivity test.

```bash
controller=(ssh -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
  -i "$ci_host_key" -- "nixbot@$ci_host")
"${controller[@]}" help
"${controller[@]}" check-bootstrap --host "$host" --sha "$commit"
```

## Known Failure Signatures

- `Deploy config not found: hosts/nixbot.nix`
  - Check `--sha` and the inventory path in the selected checkout.
- `jq: command not found`
  - missing `jq` on CI host.
- `unknown option -- -`
  - missing `ssh ... -- <target> ...` separator.
