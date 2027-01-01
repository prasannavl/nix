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

### `2c76b89c2` through `8976be404` — retire the transition machinery

- All seven handoffs complete. Removed bridge outputs, L5 restart exceptions and
  the one-use pilot check. `2ab6f5291` returned the lock to AZ `main` at
  `a68c8b7`. `e5754a222` coalesces timezone events; `b9b3de1d0` waits for
  Tailscale before serving DSH. L5 took these changes in generation 253.

### `b6ac281fd` through `b284e3774` — published Pvl master

- Documented retained state, bound projection publication to `master` and
  restored tunnel, Prism and PDF selectors. No new AZ revision. Publication did
  not deploy these changes or enable CI.

### `e442d7ee8` — public AZ pin

- Use `github:abird-ai/az` at signed `588a0f8`, the transient activation PATH
  fix on top of `a68c8b7`. GitHub verified the backport and its merge into AZ
  `main` at `0904405`. No other lock entries changed.

### `221eb4585` and `d98a373fd` — operator and developer guidance

- Point GCP takeover at native plan review, not a Bash deploy. Correct service,
  ingress, Incus, composition and packaging guides for the extracted AZ APIs.

### `80c739d65` — native self-deploy lock

- Pin AZ `060ebd6`, the signed lock fix on `588a0f8`, merged into AZ `main` at
  `a9925f2`. Keep normal locking and inventory SSH defaults on A1. No other
  inputs changed.

### `232d0f794` — published operator guidance and fleet rollout

- Document native locking and default SSH. All seven running systems and
  profiles match this revision. X2 has the patched caller. No bridge or
  state-root change.

### `58f51cf28` — isolated runner qualification

- Add manual, read-only `nix-deps.yaml` for an exact Pvl commit. No production
  environment or controller access.

### `ea358278b` — online agent relocation

- Pin signed AZ `747531d` on `060ebd6`, merged at `262f746`. Keep all seven
  paths unchanged in this revision. The signed backport passed agent,
  generation, controller and VM checks, including refusal and reversal. Neither
  this revision nor its A1 successor `984ca5a46` was deployed.

### `bb4805edc` — single-CLI relocation

- Pin signed AZ `19142fc`, merged at `53bc8e7`. Keep all seven installed paths.
  `az agent relocate` replaces the standalone helper. VM checks covered direct
  switch refusal, lock contention, recovery before activation, and forward and
  reverse switches preserving state identities.

### `ad82eb8c1` — A1 canonical agent state

- Default A1 to `/var/lib/az/agent` and its `backups/`. Keep X2, L5 and all four
  guests on the existing binding.

### `789fd7a65` — X2 and guest canonical agent state

- Default X2, Vlab, VK, Vlab-1 and VK-1 to `/var/lib/az/agent`. Keep L5 on the
  retained path. No change to A1 or the AZ pin.

### `c3b394897` — L5 canonical agent state

- Remove the last retained binding and its helper. All seven hosts now use
  `/var/lib/az/agent` and its `backups/`. No AZ pin change.

### `d2521a6ec` — AZ main

- Pin `007735102` after the relocation merge. No other inputs or host policy
  changed. Upstream runs agent relocation fixtures outside the Nix sandbox.

### `a677c921f` — optional deployment policy

- Keep L5 optional. For `deploy` and `run`, only strict hosts may appear in
  `--require-hosts`. Verify L5's deployment result separately.

## Uncommitted

- [!] Production CI only: `nixbot.yaml` manually disabled, no incomplete runs.
  Get approval to enable, then separate approval for `build`, `hosts=pvl-a1`,
  `dry=true`, `force=false` and GitHub `prod` review. Recheck `master` and the
  queue first. Verify GitHub → Tailscale → X2, the configured builder, exact
  revision, selection and system path before closing. See
  [CI requirements](../../docs/playbooks/nixbot-deploy.md#production-ci).

## Tests and verification

### 2027-01-01 — fleet and CI qualification

- [x] All seven hosts including L5: `nixos-version --json` reported `a677c921f`
      (AZ `007735102`), current system matched profile, both watchers and holds
      active, no failed system units. `/var/lib/az/agent` configured; no legacy
      state or runtime directories. Removed L5's last empty
      `/etc/abird-host-agent` with `rmdir` and rechecked health.
- [x] Hosted
      [nix/deps](https://github.com/prasannavl/nix/actions/runs/53082356939)
      passed on `a677c921f`. The `deps` job ran both dependency commands and
      checked that `flake.lock` was unchanged. No production credentials.
- [x] X2 `nixbot`: fresh SSH checkout without forwarding and full mirror matched
      `a677c921f`. Anonymous AZ fetch in an empty store without substitutes
      matched the locked NAR hash. Running X2 system, restricted entry, managed
      launcher and package matched the signed configuration.
- [x] Pinned Nixbot helper, module, runtime and AZ generation checks passed.
      Isolated managed command rejected local-only `tofu` and an untracked
      controller. With the X2 fixture and preloaded sources, `build --dry`
      selected only A1 and matched its running system. Local builder, no live
      ingress or activation.
- [x] `master` advanced to `d1984ede8` during qualification. Workflow, lock and
      X2 launcher unchanged. A1's evaluated system differs; the hosted result
      above is for the deployed revision only.

### AZ `007735102` — local pin validation

- [x] AZ CLI, tool parity, service bindings, NixOS core, child flake parity,
      repository config and configuration family checks passed. CLI listed all
      seven hosts. All toplevels evaluated with `/var/lib/az/agent`; transition
      contracts matched `211f49034`. No host builds or activation.

### 2026-12-30 — L5 relocation

- [x] Read-only `az fleet plan` selected only L5. Generation 254 current,
      profile and loader default; booted 253. Agent idle, no canonical peer. Pi
      Web HTTP 200. Both web service invocations, boot ID and all 11 state
      identities unchanged across preparation.
- [x] A1 local builds: exact 254, signed `789fd7a65` at the old path and
      isolated unsigned canonical preview. Same boot artifacts, ten resources
      and placement. Both web units change only `PATH` at each step.
- [x] Matched 4,459 registered closure entries for the signed bridge and CLI.
      L5-only `az fleet deploy` on AC with sleep inhibited: 254 → 255. Receipt,
      current, profile and boot default matched `789fd7a65`. Booted still 253.
      All 11 state identities preserved at the old path. Both managers healthy,
      10 resources and no jobs, holds or deferrals. Pi Web and Open WebUI HTTP
      200; DSH expected 401 locally and over HTTPS. Sleep inhibitor released.
- [x] Push lint, GitHub signature, exact `c3b394897` L5 and CLI builds,
      `pvl-az-bindings` and `pvl-nixos-core` passed. Evaluated seven canonical
      bindings. Matched all 4,459 closure entries on L5.
- [x] `az agent relocate` on AC with sleep inhibited: 255 → 256. Current,
      profile and loader default matched 256; booted stayed 253. All 11 state
      identities preserved, old root absent. Ready, 10 resources, no jobs,
      holds, deferrals or failed units. Web checks passed again with stable
      post-switch PIDs. Fresh plan compatible; fleet receipt belongs to 255.

### 2026-12-30 — X2 and guest relocation

- [x] `az fleet plan` at `ad82eb8c1` selected exactly X2 and the four guests.
      Inventory SSH: matching profiles and boot selections, idle state on the
      expected mounts, no canonical peers. Verified guest controllers, sole
      volume attachments and retained recovery pairs. No restore or switch.
- [x] Local builds matched all five running systems. Built `ad82eb8c1` and
      unsigned target previews. Resource declarations, placement and Incus
      lifecycle units unchanged. X2 and Vlab tunnel gates change.
- [x] Push lint and GitHub signature verified. Built `789fd7a65`, checked the
      signed systems and staged closure registrations. `az fleet deploy` to
      `ad82eb8c1` on all five, then `az agent relocate` one at a time: X2 1020 →
      1021 → 1022, Vlab 188 → 189 → 190, VK 185 → 186 → 187, Vlab-1 187 → 188 →
      189, VK-1 184 → 185 → 186.
- [x] Current, profile, X2 loader and guest init selectors matched. All 55 state
      identities preserved; no old trees, jobs, holds or deferrals. No failed
      units. All 21 X2 ready targets active, mirror at `789fd7a65`, both tunnels
      registered. Guest UUIDs and PIDs unchanged. No reboot. Fresh plan
      compatible; completed fleet receipts belong to the bridge.

### 2026-12-30 — A1 relocation / AZ `19142fc`

- [x] GitHub verified both signed Pvl revisions. Push lint, exact A1 builds,
      `pvl-az-bindings` and `pvl-nixos-core` passed. Seven bindings evaluated;
      only A1 changed.
- [x] Independent `az fleet deploy` to 1223 (`bb4805edc`), then local
      `az agent relocate` to 1224 (`ad82eb8c1`). Verified both switches:
      current, profile and boot default matched, booted stayed 1218. All 11
      identities preserved, old root absent after relocation. Ready, 10
      resources, no jobs, holds or deferrals. Pi Web HTTP 200 after both
      restarts; desktop session unchanged, watchers and managed services active,
      no failed units.

### 2026-12-30 — `232d0f794` / AZ `060ebd6`

- [x] Current and profile match exact systems: A1 1222, L5 254, X2 1020, Vlab
      188, Vlab-1 187, VK 185 and VK-1 184. Managers healthy, readiness,
      watchers and holds gates active. Booted paths still older. All physical
      kernels, initrds and parameters match. Guest checks via X2; the X2 server
      certificate mismatch on A1’s direct Incus route remains unresolved.
- [x] All seven live trees: eight root-owned directories and three empty
      single-link locks, no canonical peer. Expected `/` or guest `/var/lib`
      mount. Metadata only, not a writer fence. No-IFD evaluation at a fixed
      revision: defaulting the agent changes its authority and backup root, not
      controller, placement, 49 resource declarations or empty desired sets.
- [x] Built both configured readers for physical hosts and guests. Networkless
      tmpfs per host: actual state and authority checks accepted matching pairs
      and refused mixed pairs. Forward and reverse rename preserved all 11
      identities and empty status v3. Checked dangling peer, busy lock and
      unexpected payload cases. Synthetic state, not a signed system build,
      restore or boot.
- [x] X2 `nixbot`: exact clean Pvl checkout over configured SSH and anonymous
      HTTPS. Both X2 and A1 independently fetched locked GitHub AZ in empty
      stores without substitutes and rehashed the source against `flake.lock`.
      Full X2 mirror and tracking ref match master. Repeat on repin.
- [x] A1 anonymous depth-two checkout with fresh home and cache, existing Nix
      build store: `nix run .#lint -- deps`, `nix run .#nixbot -- deps` and
      workflow `nix run .#lint` passed (diff mode, seven hosts). Tested the new
      workflow shell steps, including rejection of invalid or mismatched SHAs.
- [x] X2 has exactly one matching restricted entry. Loopback OpenSSH with test
      keys, installed wrapper derivation, private full mirror and local builder:
      rejected local-only `tofu`; `build --dry` selected only A1 and returned
      its exact running system. Default remote builder stopped without a deploy
      identity. Two-revision fixture `deploy --dry` built only the requested
      non-tip host revision, printed the fixed PATH and left no activation
      records or run worktrees. No production ingress or switch.
- [x] Locked AZ `nix build --no-link`: `az-agent`, `az-agent-generation`,
      `nixbot-helper`, `nixbot-runtime`, `nixbot-module`, `az-cli-publication`.

### Native self-deploy lock

- [x] AZ: 134 CLI tests passed across five suites. The old package failed at
      chmod on an isolated read-only root-owned lock. The pinned `060ebd6`
      package acquired, respected contention and released without changing the
      inode or permissions.
- [x] Pvl: `nix build --no-link` passed `az-cli`, AZ tools and bindings, child
      parity and NixOS core. All seven evaluated agent and controller ownership
      declarations and state paths matched `5da6524e1`. No live deployment.

### 2026-12-30 — A1 revalidation

- [x] Remote Pvl `master` = `b284e3774`; GitHub verified this commit and the
      locked AZ `a68c8b7`. Public AZ `main` = `c306e28`, not adopted. Production
      `nixbot.yaml` manually disabled, no incomplete runs across all pages. PR
      lint, build and Terraform workflows remain enabled.
- [x] Exact `b284e3774`: `nix eval` with IFD disabled forced all 50 x86_64-linux
      check derivations and seven enabled agent bindings. `nix build --no-link`
      passed `pvl-az-bindings`, `pvl-az-tools`, `pvl-child-flake-parity` and
      `pvl-nixos-core`. No full flake check or fleet build.
- [x] Public Git HTTPS on A1 matched the locked AZ revision and NAR hash.
      `--override-input az` at that revision preserved all three tool
      derivations without writing the lock. Not a hosted or X2 cold acquisition
      test.
- [x] Local, strict SSH and Incus inspection: A1 1221, X2 1019, Vlab 187, Vlab-1
      186, VK 184 and VK-1 183 run `8976be404` with different booted paths. L5
      booted 252, `18b41bd24` (AZ `e625dbb49`, still advertised on
      `feat/agent-legacy-handoff`). All seven current/profile paths agree,
      manifests match running revisions, both AZ paths and the holds unit are
      active. No fresh private queue, lock or admission check.
- [x] Snapshot pairs present for both Vlabs and nested VK. VK-1 recovery copy
      stopped, start-protected, no active NIC, matching custom volume. No
      restore test.
- [x] X2 mirror HEAD and tracking ref both `2ab6f5291`, behind public master.
      Installed Nixbot executable matches both `8976be404` and `b284e3774`.
      Neither AZ `a68c8b7` nor `c306e28` sets the transient activation PATH. X2
      SSH source access per handoff; desktop sudo required a password, so the
      service-account check was not repeated. No refresh or dispatch.
- [x] Six system managers running. L5 degraded: `dsh-web-serve` failed with
      `NoState` at boot. Pi Web and DSH Web running, Tailscale online with the
      3080 proxy configured. `/etc/abird-host-agent` empty; left intact.

### 2026-12-30 — L5 preparation on A1

- [x] Strict SSH confirmed 250 legacy, 251 dual view, 252 AZ only. Booted,
      current and profile matched 252. Current and ready share an inode and
      match the installed producer. No polling waiter, active UID 1000
      missed-starts path. Both web services running with restart exceptions.
- [x] `nix build --no-link` at the signed commits reproduced 252 (`18b41bd24`)
      and built ordinary `pvl-l5` at `b284e3774` (AZ `a68c8b7`). Nixbot plan and
      system derivations agree. Same kernel, initrd, arguments, configured
      agent, authority, placement and desired state. Only revision changed in
      the resource manifest and only adapter program in the admission domain.
      New dispatcher has no bridge exception. Both web units change PATH and
      resume normal restart policy. Serve gains a wait and retry.
- [x] Before acquisition, all 4,424 common paths matched registered NAR hashes,
      sizes and references. L5 lacked 31 candidate paths (13.6 MiB NAR).
- [x] Networkless A1 tmpfs, empty fixture: native admission and the incoming
      generation checks passed forward, reverse to 252 and candidate boot with
      matching profile. Zero deferrals. Not live admission, activation, boot or
      rollback.
- [x] Separate in-memory L5 projection to `/var/lib/az/agent` preserved all ten
      IDs, placement and zero desired operations but changed the backup root and
      authority. Not a live-switch candidate. No canonical system built.

### 2026-12-30 — L5 acquisition and approved switch

- [x] Clean signed `b284e3774` on A1, temporary verified host-key overlay,
      default route. Verified `nixbot` and noninteractive sudo. Native plan:
      only `pvl-l5`, compatible. A1's root-owned lock directory rejected chmod;
      the parent held the same exclusive flock throughout the retry. Native
      `az fleet prepare` completed Build and Acquire: `pvl-l5 acquired`.
- [x] L5: all 4,455 registered NAR hashes, sizes and references matched A1.
      `nix-store --verify-path` passed for all 31 additions. A temporary
      indirect GC root retained the candidate outside profiles until acceptance.
- [x] Booted, current, profile and loader default still 252. Same inactive
      successful receipt, 16 logs and 16 results. AZ ready, ten resources, no
      jobs, holds or deferrals. Same three empty lock inodes, no second root.
      Both web PIDs unchanged; only `dsh-web-serve` failed as before. No switch,
      reboot or CI dispatch during prepare.
- [x] L5 only, on AC with sleep inhibited and independent SSH. Native
      `az fleet deploy --goal=switch --no-rollback` passed activation and
      health. New successful receipt, writer inactive, 17 logs and 17 results.
      Running system, profile and loader default match the staged 253. Booted
      252 retained. No reboot or state move.
- [x] Same authority, ten resources and three lock inodes. Ready producer, both
      watchers, holds gate and user missed-starts path active. Status v3, no
      jobs, holds or deferrals. System and user managers running, no failed
      units. Greeter and SSH active. Pi Web and DSH Web restarted with stable
      PIDs. Pi Web and Open WebUI health HTTP 200; Serve oneshot succeeded, DSH
      returned the expected 401 locally and over verified tailnet HTTPS.
      Production CI remained disabled with an empty queue.
- [x] Subsequent reboot: booted, init, current, profile and loader default all
      253. AZ ready, same three locks, ten resources, no jobs, holds or
      deferrals. No failed system or user units. Serve started on the first
      attempt; HTTPS, Pi Web and Open WebUI health matched acceptance.
- [x] Removed only the approved L5 staging link. Generations 252 and 253 still
      registered; booted, current and profile still matched 253.

### 2026-12-30 — CI preparation

- [x] Initial `a68c8b7` trial: anonymous Git HTTPS source checks on A1 and as
      `nixbot` on X2. Isolated `nix fmt`, diff lint including all seven host
      evaluations, 50 check derivations evaluated and GCP firewall check built.
- [x] AZ: reproduced missing `stat` in both transient launchers. With an
      explicit unit PATH, matching bindings passed and mismatches blocked deploy
      and rollback. All 367 helper tests passed on both the backport and main
      trees. Pinned runtime check passed. No live activation.
- [x] GitHub pin `588a0f8`: anonymous `nix flake prefetch` as `nixbot` on X2 in
      an empty store without substituters matched the locked revision and NAR
      hash. On A1 the flake and file loaders agreed; `.#lint` and `.#nixbot`
      both passed `deps`. `nix build --no-link` passed AZ tools, bindings, child
      parity, NixOS core and the configured X2 Nixbot package. No controller
      installation, mirror refresh or hosted run. Production `nixbot.yaml`
      manually disabled; no pending runs.

### Original handoff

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
