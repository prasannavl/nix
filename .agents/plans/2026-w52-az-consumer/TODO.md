# 2026-w52-az-consumer

Base: `678ab4ad0`

## Committed

### `9edc147bb` — signed Pvl consumer

- Consume AZ `98888f0d1` for the framework, agent, CLI and Bash Nixbot. Retire
  the local providers and temporary placement staging. Keep Pvl policy, existing
  state roots and all prior input pins. Dispatch manually, dry by default; no
  push trigger in this candidate.

### `46f76cf71` — signed A1 packaging correction

- Restore the missing `lib/project.nix` export: bind `packageFor` and child
  outputs through the same AZ project. Exercise the power module's package
  default in the existing child parity check.

### `9c158edc1` — signed A1 live handoff

- Pin signed AZ `e625dbb49` on `feat/agent-legacy-handoff` (pushed and verified,
  not on main). Expose `pvl-a1-bridge` and `pvl-a1` in the NixOS and Nixbot
  build outputs only. One inventory target and service owner.

### `18b41bd24` — signed X2 and L5 release

- Retire A1's bridge. Pin X2 1016 and L5 250 for the two live handoffs. Only L5
  keeps Pi Web and DSH Web running across both PATH changes. No inventory, lock,
  CI or state-root changes.

## Uncommitted

- [x] One read-only check for both pilots: `scripts/ops/az-pilots.py`. Reuse the
      signed candidate without rebuilding for operator-only edits.
- [x] Approved window: disabled production Nixbot, checked the full queue, held
      the X2 deployment lock during each cutover and excluded SSH through
      reboot. Accepted Vlab and nested VK before taking Vlab-1 and delegated
      VK-1 down. See the
      [deployment playbook](../../docs/playbooks/nixbot-deploy.md).
- [x] Second window: cold-migrated VK, verified Vlab and VK, then cold-migrated
      VK-1 and verified delegation. All four guests now run `9edc147bb`.
- [x] A1 live on signed `9c158edc1`: 1218 → 1219 (bridge) → 1220 (AZ only).
      Running system, profile and boot default agree. No reboot. See the
      [A1 procedure](../../docs/playbooks/nixbot-deploy.md#a1-workstation).
- [x] Replace A1's one-use outputs with host-specific X2 and L5 pairs in
      `hosts/agent-handoff.nix`. No lock, inventory or agent root changes.
- [x] Signed, built and deployed X2, then L5. Fast-forwarded local `master` from
      `678ab4ad0` to `18b41bd24`. See the
      [operator deploy](../../docs/playbooks/nixbot-deploy.md#routine-operator-deploy).
- [x] Retire both pairs and L5's temporary restart exceptions after acceptance.
      Restore the normal flake outputs. Keep the installed agent state roots.
- [ ] Keep Bash out of bound activation until its PATH is fixed.
- [!] Pvl source publication approved separately from CI. AZ remains private.
  The operator can read AZ; X2's Nixbot reader gets "Repository not found". Keep
  Nixbot disabled until the controller can read the pin from a clean checkout
  without forwarded credentials.

## Tests and verification

- [x] Before cutover: all seven on `678ab4ad0`, schema-3 placement, no staging
      entries. Neither pilot had job data or holds. Both VKs running. A1 already
      degraded (automatic-timezoned).
- [x] Signed `9edc147bb`: `nix eval` without IFD forced all 49 x86_64-linux
      check derivations; `nix build --no-link` passed 47 selected checks
      including AZ tools, child parity, Incus, Podman, service moves and GC.
      Offline Rust shell Cargo metadata resolved the three remaining workspace
      members. Cloudflare validation and Prism binary checks evaluated only.
- [x] Scoped Alejandra, deadnix, statix, ShellCheck, shfmt, actionlint and
      `git diff --check` passed. File-based pins, isolated installer source
      validation and opt-in check evaluation passed (not extended builds).
- [x] Signed `9edc147bb` builds, Vlab then Vlab-1: resource IDs, backup paths,
      Incus helpers and guest restart triggers match the installed systems. Both
      candidates have a bound AZ agent and register `serviceMoves`.
- [x] No Pvl manager registration, common publication lock, local-run journal or
      installed workflow store found in the inspected paths. L5's separate user
      journal belongs to another repo and remains pinned. Do not infer absence
      in private accounts from an unprivileged check.
- [x] Each pilot: retained 28 Nixbot result/log pairs. Restored eight agent
      directories and three empty locks in networkless tmpfs. Configured status
      v3, hold list and candidate self-admission passed; no inode replacements
      or second state root. Not a guest restore.
- [x] Networkless Incus drill on X2: protected starts refused, stopped init
      selection verified both ways. Restored a disposable Btrfs root and custom
      volume together; old selector and lock returned, later marker absent. No
      production clone boot, credentials or live rollback.
- [x] GitHub confirmed cancellation of production runs #524 then #522. No
      release or manual dispatch. The base revision had an all-host trigger.
- [x] `python3 scripts/ops/az-pilots.py 9edc147bb --interface enp2s0`: 1,238 /
      1,124 common paths matched registered hash, size and references; both
      guest configurations matched. Empty queue, correctly stopped on enabled
      workflow. In-memory checks rejected volume, guest, revision and store
      drift. Ruff, ShellCheck and Markdown lint passed.
- [x] Cold boots on 2026-12-24: Vlab 185 → 186, Vlab-1 184 → 185. Signed
      `9edc147bb` matched booted/current/profile/init and every registered
      closure path (1,281 / 1,166; zero delta). AZ-only watchers, fresh
      readiness, status v3, no jobs, holds or deferrals. Same three lock inodes
      and 28 successful activation result/log pairs each.
- [x] After the Vlab boots: pinned SSH and healthy systemd on all four.
      Unchanged VK UUIDs, closures, controller and lifecycle tags. Vlab:
      Tailscale online, four Cloudflare connections. VK retained static IPv4;
      automatic IPv6 prefix changed. Vlab-1 started VK-1 through delegation;
      both static addresses matched.
- [x] Original SSH sockets and Incus protections restored. Removed temporary
      staging roots; retained both generations and both `pre-az-9edc147bb`
      snapshot pairs. X2 remained on `678ab4ad0`. Final Nixbot queue empty.
- [x] VK 182 → 183, then VK-1 181 → 182. Both signed systems built serially; 37
      paths staged each. Booted/current/profile/init agreed; all 1,064
      registered paths matched per guest. User units, Home Manager, pinned SSH,
      networking, controllers, AZ readiness and status passed. Same UUIDs, three
      lock inodes and 27 successful activation pairs each at cutover. VK-1's
      count fell from 28 to 27 before cutover around the scheduled 30-day
      cleanup. No unpaired records.
- [x] Both agent readers passed isolated state restores. Rehearsed nested
      directory snapshot restore and protected same-project VK-1 copy/restore on
      empty fixtures. Retained both cold recovery pairs; no live rollback or
      policy change. Removed temporary SSH gates and staging links. Public
      master unchanged, Nixbot disabled and full queue empty.
- [x] A1 working tree: `nix build --dry-run` for the full system passed.
      Targeted evaluation confirmed systemd-boot, LUKS, no initrd SSH, the
      retained agent root and the exact installed power-profile executable.
      Built `pvl-child-flake-parity` and `auto-power-profile` offline. Scoped
      Alejandra, deadnix, statix and diff checks passed. Pre-existing
      `automatic-timezoned` failure: start limit after repeated restarts.
- [x] A1-only `nix build --no-link` at signed `46f76cf71`: 4,648 paths, 4,571
      registered on A1 with matching hashes, references and sizes. Verified
      transfer of the 77-path delta. Unchanged kernel, initrd, ten resource IDs,
      backup root, placement and desired state.
- [x] A1: rebuilt signed `678ab4ad0` at the exact 1218 path. Same Nixbot
      authorized key and passwordless sudo policy on both builds. Only revision
      changed in the resource manifest. UID 1000 has the legacy login waiter.
      Historical Pvl `08cc534d6` lacks binding and predates the reload fix.
- [x] Networkless empty-state trial: both self-admissions and hold reads passed
      without replacing locks. Forward fleet refused the missing dispatcher;
      1218 refused the absent legacy registry. Candidate pre-switch rejected
      retired config for dry activation and boot. Reverse fleet rejected the
      binding change. Separately, the live unit guard saw the old watcher.
- [x] Isolated tmpfs: both signed systems' common systemd-boot writer generated
      entries with identical kernel and initrd bytes. Profile, loader default
      and exact init agreed forward and back. Not firmware, live state restore
      or boot acceptance.
- [x] Pinned Nixbot access: verified all 4,648 registered paths and rehashed the
      77 imported paths. Both signed readers passed against isolated copies of
      the idle state, retaining three lock files. No pending work. Preserved 35
      activation result/log pairs. No profile change, unit stop or reboot.
- [x] Isolated AZ patch: agent and generation checks passed. Local A1 bridge and
      retirement builds passed adjacent forward and reverse admission, read-only
      health and lock checks. Reproduced the physical post-promotion `boot`
      refusal; patched admission allows matching current/profile only and
      rejects a different target. Not a rollback or firmware test.
- [x] Disposable NixOS VM: active legacy watchers vetoed the switch. After
      stopping idle paths and the hold gate, both `switch-to-configuration test`
      transitions passed with an existing user manager. Verified AZ watchers,
      removal of the compatibility view and user service after manager restart.
      Not a signed deployment.
- [x] Signed `9c158edc1`: both Nixbot plans matched the A1 system derivations,
      predecessor and binding. Built serially (4,649 / 4,648 paths). Compared
      with 1218 plus prior staging: 53 extra paths, 37 MiB uncompressed. Same
      kernel, initrd, arguments, SSH key, sudo policy and ten resources.
- [x] Signed systems passed adjacent forward/reverse and boot admission checks
      in networkless tmpfs. Both packaged Bash callers' acquisition, activation
      admission and health probes passed there. AZ agent/generation and Pvl
      tool/child parity checks passed. Full fleet lint and flake check not run.
- [x] A1 live: verified both closures and rehashed 53 new paths. Held the Nixbot
      session through both switches; both user managers stayed up. Predecessor
      Bash Nixbot deployed 1219. AZ Bash's supervisor lacked `stat`; verified
      refusal before activation, no lock or binding change. Signed native
      `az fleet` passed plan, deploy and health for 1220.
- [x] Verified loader default and exact init, active desktop, pinned SSH, Open
      WebUI and three ROCm containers, AZ readiness and watchers, ten resources
      and no jobs, holds or deferrals. Same three lock inodes and 38 paired
      activation records. System healthy. Booted remains 1218. Removed the
      temporary roots, offline export and sleep inhibitor. Production workflow
      paused and queue empty.
- [x] Pinned SSH: X2 1016 (27 resources), L5 250 (10), both running `678ab4ad0`.
      Healthy; no jobs, holds or deferrals. Public master unchanged, production
      workflow disabled and queue empty.
- [x] Local module on `9c158edc1` inputs without a release revision: built X2,
      then L5, two configurations each. Seven owners, Nixbot plans and agent
      bindings match. Adjacent switch, reverse admission and boot guards passed
      in networkless tmpfs. Same kernel, initrd, placement, declarations, sudo
      and SSH access. Not a signed build or deployment.
- [x] X2: same Incus lifecycle units and restart triggers. Only the instance
      image field changes. Allow for tunnel, repository refresh and 21 active
      application services on the first switch. L5 Pi Web and DSH Web differ
      only in PATH and restart policy. Open WebUI may restart. Scoped Alejandra,
      statix, deadnix and diff checks passed.
- [x] Signed `18b41bd24`: X2 1016 → 1017 → 1018. Verified both closures,
      transferred 206 missing paths and rehashed the 208-path delta. All 21
      application targets ready; tunnel, cache and repository mirror healthy.
      Same guest PIDs, including nested VK and delegated VK-1. 27 resources,
      unchanged agent locks and 32 paired activation records. Booted 1015.
- [x] L5 250 → 251 → 252: verified both signed systems and rehashed 102 extra
      paths. Both operator PIDs retained through both switches, Open WebUI
      ready, ten resources, same locks and 31 paired activation records.
      Booted 248. Both hosts: current, profile and loader agree, AZ-only
      watchers, no jobs, holds or deferrals. Released roots and inhibitors.
- [x] Clean local master clone: pinned `az fleet plan` found compatible
      ownership and matching running/profile paths for all seven hosts. No fleet
      build or redeploy. Exact admission still runs at deployment.
