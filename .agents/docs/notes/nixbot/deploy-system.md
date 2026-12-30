# Nixbot Deploy System

## Scope

Bash controller behavior and trust boundaries. For current operator deployment
and CI restrictions, follow the
[deployment playbook](../../playbooks/nixbot-deploy.md).

## Entrypoint and packaging

- The locked AZ input owns `pkgs/nixbot/nixbot.sh` and its packaging.
- `scripts/nixbot.sh` delegates to `pkgs/tools/nixbot/nixbot.sh`, the Pvl
  compatibility entrypoint for controller re-execution. It runs the selected
  checkout's `.#nixbot` without local or remote builds.
- `run` is the explicit full-workflow entrypoint. Other top-level actions stay
  first-class modes: deploy, build, local dev-build, Terraform phases,
  dependency checks, and bootstrap checks.
- `--host=HOST` selects one exact host. It is mutually exclusive with `--hosts`
  and does not accept `all`, groups, globs, lists, or exclusions.
- `--group=GROUP` selects a deployment workflow scope. It is repeatable and
  accepts comma- or space-separated exact group names. Selected groups remain
  available to group-scoped hooks, Terraform projects, and integrated checks
  while supplying the base host set.
- `--hosts` filters the selected group scope, or the full inventory when no
  group is selected. It accepts exact host names, comma/space-separated lists,
  `all`, shell-style globs, and `-`-prefixed exact or glob exclusions such as
  `all,-pvl-a1`. An exclusion-only selector starts from the current group scope
  or the full inventory. Unknown hosts, exclusions, and hosts outside an
  explicit group scope fail closed.
- `config.defaultGroup` and `config.defaultHosts` supply omitted group and host
  selection. This repository declares neither, so the shared fallback remains
  every inventory host. A CLI `--host` or `--hosts` overrides `NIXBOT_HOSTS`.
- `--ci-trigger` preserves group context and forwards singular `--host` or
  plural `--hosts` filters instead of flattening groups into host names.
- `dev-build` is local-only. It runs from the current checkout instead of the
  managed repo worktree, rejects `--sha` and `--ci-trigger`, and writes
  `result-dev/<host>` links in the repo root as temporary GC roots. Clearing
  those roots is `rm -rf result-dev`.

## Core architecture

- Use native `az fleet` for operator switches. The CI forced command still
  invokes installed Bash Nixbot, not the operator CLI.
- AZ `pkgs/nixbot/nixos-module.nix` owns the NixOS service integration: primary
  `nixbot` user, trusted-user wiring, sudo policy, age identity paths, state
  directories, optional CLI exposure, outbound SSH client config, and
  repo-specific forced-command ingress.
- Host common modules own policy:
  - `hosts/common/all.nix` enables `services.nixbot` by default and sets normal
    deploy/login authorized keys.
  - CI host common modules add `services.nixbot.repos.<name>` entries plus
    `age.secrets` for the deploy SSH identities used by outbound Git and host
    deploy SSH.
- `users/userdata.nix` carries identity metadata for humans and automation.
  `nixbot.sshKeys` and `nixbot.ciSshKeys` are the single public-key source for
  deploy trust, CI ingress trust, and secret recipients.
- The deploy system separates:
  - SSH deploy identity
  - per-host machine age identity
  - CI host forced-command ingress identity
- Worktree isolation is for concurrency and checkout safety, not for reducing
  operator trust.

## Connectivity and bootstrap model

- Normal targeting prefers `nixbot@host`. Bootstrap is a fallback path unless
  explicitly forced.
- CI host-triggered runs may flatten leading self-targeting proxy hops, but they
  must retry the full configured proxy chain before falling back to bootstrap.
- Self-target deploys should execute locally only when the current runtime user
  is already the deploy user. Local operator runs should preserve the normal
  `nixbot` SSH trust boundary.
- Physical self-target identity is separate from permission to execute locally.
  When an operator run holds the controller host-local action mutex but reaches
  that same machine over the normal `nixbot` SSH boundary, its supervised
  activation and rollback must reuse the outer mutex rather than recursively
  acquiring the identical target lock, but only when the controller owns the
  canonical target-lock inode. Custom controller lock paths, external targets,
  and runs using `--skip-global-lock` still acquire the target-side activation
  lock.
- Generated proxy wrappers must preserve per-hop SSH users and identity files
  and emit IPv6-safe forwarding targets.
- Host config may use `proxyCommand` for explicit transports such as Cloudflare
  Access. Proxy command templates support `%h` and `%p`, compose with
  `proxyJump`, and use generated wrapper scripts so nixbot can keep SSH config
  and known-hosts isolation intact.
- SSH control-master reuse is acceptable for direct primary and bootstrap
  contexts, but stale control sockets must be cleared when readiness or
  bootstrap state changes.
- `prepare_deploy_context` currently reads target fields line by line. A
  multiline `knownHosts` value shifts later fields, including `bootstrapKey`,
  and can reject before activation. Supply one authenticated ED25519 host-key
  line per selected host while preserving strict verification. This is the
  documented upstream operational limitation, not a parser repair.
- `nixbot` SSH invocations must ignore ambient operator SSH config by passing
  `-F /dev/null`. Repo deploy targets must not depend on local aliases.

## Bootstrap and identity injection

- Preserve the prepared SSH identity during forced-command bootstrap checks
  unless an explicit override key is configured.
- After bootstrap key installation, immediately re-probe and promote back to the
  primary `nixbot@host` path when it becomes available.
- If a local-build deploy would still target a non-`nixbot`, non-`root`
  bootstrap user, retry primary-route promotion during parent-settle preparation
  and fail before remote closure import if the primary route stays unavailable.
- Host age identity injection is a standard pre-activation step. The runtime
  path must be readable by `nixbot`, not only by root.
- Prepare host age identity material once per host and reuse the resolved file
  and checksum across prechecks, injection, and activation-context validation.
- Activation-context visibility probes must use explicit
  `/run/current-system/sw/bin` paths inside transient units.

## Runtime workspace and locking

- Each run should allocate paired runtime and diagnostic directories with the
  same id:
  - runtime: `/dev/shm/nixbot/run-XXXXXX`
  - diagnostics: `/dev/shm/nixbot/diag-XXXXXX`
  - if `/dev/shm` is unavailable, both fall back under `${TMPDIR:-/tmp}/nixbot`
- Runtime contains the detached repo worktree, decrypted secrets, SSH control
  sockets, Terraform plans, self-target temp files, build result symlinks, build
  output path files, rollback snapshots, and phase artifacts.
- Keep an explicit `NIXBOT_RUNTIME_WORK_DIR` short enough for OpenSSH control
  sockets. A deeply nested path plus the generated control-socket suffix can
  exceed the Unix socket limit before rollback snapshots. The separate
  `NIXBOT_RUNTIME_DIAG_DIR` may use a longer path.
- Diagnostics contains logs, status files, and stderr captures. It must stay
  safe to retain directly without a cleanup or sanitization pass.
- Interactive host log output may normalize high-volume activation, closure
  copy, agenix, unit-action, and health-check rows for readability. Persisted
  per-host logs keep the raw unnormalized output, and GitHub log mode bypasses
  the interactive formatter.
- Parallel remote builds prewarm the build-host SSH ControlMaster before fanout
  so per-host builds reuse the same socket instead of racing to create it.
- Remote builds use `--eval-store auto`, `--store ssh-ng://<build-host>`, and
  `--fallback`. Evaluation stays local, realization prefers the selected remote
  builder, and unavailable substitutes fall back to building instead of
  terminating the deployment boundary prematurely. Evaluation should stay local
  while realization happens on the build host; otherwise Nix can spend minutes
  materializing evaluation inputs through the remote store before the build host
  has CPU-heavy derivation work.
- Build-host resolution order is `--build-host` (or `NIXBOT_BUILD_HOST`), else
  the first `config.builders` entry from `hosts/nixbot.nix`, else the literal
  `local`. `local` does **not** name the deploy target: it realizes with
  `nix build` on the machine running the manager process, then pushes the
  closure directly with `nix copy --no-check-sigs --to ssh-ng://<target>`,
  bypassing every cache and relay path. Building on the target itself means
  naming it (`--build-host=<target-host>`), which resolves through the inventory
  like any other host resource and takes the same-resource no-transfer path.
  Legacy `nixbot.sh` defaulted to `local`
  (`BUILD_HOST="${NIXBOT_BUILD_HOST:-local}"`), so omitting the flag on the Rust
  manager now selects the configured builder instead. The `build via <builder>`
  step label is emitted only from the remote realization path, so it is direct
  evidence that `local` was not in effect for that run.
- Remote deploy builds default to `--build-host-deploy-mode auto`, resolved per
  target. Every distinct-store target first uses `cache`; a non-interrupt
  target-side failure falls back once to the signed local relay through the
  target's complete prepared SSH route, including `proxyJump` or `proxyCommand`.
  Proxy metadata describes SSH reachability, not which network context can reach
  the cache. The target-side command is not outer-retried before fallback
  because Nix owns its own download retries and the signed relay is the
  available alternative. Explicit `cache` remains strict and keeps bounded outer
  retries; explicit `local-copy` always relays. Both paths source the exact
  closure from the signed builder cache and retain the target trust-key bridge.
  When builder and target resolve to the same canonical resource, every mode
  skips HTTP and instead performs offline recursive metadata verification in
  that store before activation. Build-only copy-back remains a separate
  authenticated builder-store path.
- Build-cache config validation is fail-fast and specific: missing URL, missing
  host, and selected-build-host/cache-owner mismatches should each produce a
  distinct pre-activation error.
- Local-build transfer uses `copy_system_path_from_local_to_prepared_target`,
  which imports unsigned local outputs with `--no-check-sigs` over the
  authenticated deployment route as a trusted Nix user. Keep this separate from
  signed-cache fetching; SSH or sudo access alone does not grant Nix import
  authority. Do not expand target trusted users or disable global signature
  checks for an ad hoc copy.
- Only the `nixbot` account is added as a trusted Nix user. Direct runs from an
  untrusted operator account can still warn that the client-specified `store`
  setting is restricted; avoid broad trust expansion and run through `nixbot`
  when the warning must be eliminated.
- Quiet remote builds emit a low-noise heartbeat every
  `NIXBOT_BUILD_HEARTBEAT_SECS` seconds, defaulting to 30. Set it to `0` to
  disable. `--build-logs` / `NIXBOT_BUILD_LOGS=1` additionally passes `-L` to
  `nix build` when actual builder logs are desired. Heartbeat workers must close
  stdout because remote builds are captured through command substitution; if a
  heartbeat inherits that pipe, the wrapper can appear stuck after Nix exits.
- Long-running remote-store commands must be supervised as background jobs with
  stdout captured to an explicit temp file. Do not wrap
  `nix build --store
  ssh-ng://...` directly in command substitution: Bash
  defers the parent trap while waiting for that foreground capture, so Ctrl-C
  can interrupt Nix but leave nixbot's heartbeat/retry wrapper alive.
- Long-running commands that capture stdout, including local builds, dev builds,
  remote builds, and transport checks, should use the shared supervised capture
  runner. Do not add new command-substitution wrappers around `nix`, `ssh`,
  `tofu`, or other potentially long-running commands; the runner owns the child
  process tree, temp stdout capture, optional stderr tee, and signal-status
  restoration.
- Host-local remote scripts should be modeled as `_remote_*` Bash functions and
  emitted through the shared remote-function command builder. Avoid adding new
  large inline heredoc command bodies unless the payload is data, not reusable
  remote behavior; tests should at least parse generated remote snippets with
  `bash -n`.
- Retry loops must test `is_signal_exit_status` before transport retry,
  parent-readiness retry, or post-failure verification. `130` and `143` are
  control flow, not ordinary operation failures.
- Operator-visible local wait and polling loops should use
  `sleep_for_retry_or_signal` so Ctrl-C cannot be consumed as a transient wait
  failure. Deliberate cleanup grace sleeps and remote-side helper sleeps are
  separate contracts.
- Successful runs remove both runtime and diagnostic directories. Failed,
  interrupted, or hung-up runs always remove runtime and retain diagnostics only
  when the diagnostic tree contains actual files, moving non-empty `diag-XXXXXX`
  to `/var/tmp/nixbot/diag-XXXXXX` when the run used `/dev/shm`. Empty
  diagnostic scaffolding must be removed instead of leaving empty `/dev/shm` or
  `/var/tmp` directories behind.
- EXIT cleanup runs through a trap-specific wrapper over a best-effort cleanup
  core. Individual cleanup helpers may fail without skipping runtime removal,
  while direct cleanup callers keep their original `errexit` state.
- `nixbot clean` and `nixbot --clean[=auto|all]` are local cleanup actions.
  `auto` removes stale `/dev/shm/nixbot` and `/var/tmp/nixbot` run/diagnostic
  directories older than one day; `all` removes those roots entirely.
  `--clean --ci-trigger` forwards the same hostless cleanup request to the CI
  host and does not accept `--dirty-staged`.
- `az host clean --hosts HOST --scope nixbot --dry-run` previews target
  selection and agent arguments, not files. The `nixbot` scope covers Nixbot
  locks only. The `podman` scope covers Podman lifecycle locks and unused
  anonymous volumes (names of 64 hex digits). The default `deploy` scope
  combines both. The agent skips held locks by default.
- Interrupt cleanup terminates registered background jobs, SSH control masters,
  and same-process-group nixbot wrapper processes. The wrapper cleanup is
  guarded so it only runs when nixbot has a distinct process group from its
  parent.
- Managed repo locking must cover the first clone path as well as steady-state
  repo refreshes.
- Repo-root locks must recover from stale owners rather than spinning forever.
- `--skip-global-lock` / `NIXBOT_SKIP_GLOBAL_LOCK=1` skips only the
  operator-machine host-local action mutex for manual overlapping nixbot runs.
  It does not bypass deploy activation locks, rollback locks, or target-host
  systemd serialization.
- The operator-machine host-local action mutex uses the persistent
  `/dev/shm/nixbot-host-local.lock.d` directory inode. It is created mode
  `0755`, opened read-only, and never unlinked during release or EXIT/error
  cleanup. This lets different local principals lock the same inode without
  leaving an unwritable regular file or splitting waiters across replacement
  inodes.
- Native `fleet prepare` takes the same host-local action mutex as build and
  deploy, before preparing the workspace. `Host-local lock: waiting` shows a
  live elapsed timer on terminals and prints once in redirected or CI logs. The
  acquired status shows the final wait duration below `Source`, where available.
- Native `--use-repo-script` stages its worktree outside fleet cleanup roots.
  For `prepare`, the parent holds the lock through execution because older
  children don't acquire it. For other actions, the parent releases its lock
  before launching the child, which can acquire its own lock without deadlocking
  or exposing the worktree to `clean all`.
- `--dirty-staged` overlays must fail closed if the cached diff cannot be
  applied cleanly. Local runs generate the overlay from the staged index; CI
  host-triggered runs send a binary staged patch over SSH stdin and require the
  remote detached worktree to be at the matching base commit. Unstaged tracked
  and untracked files are intentionally ignored. If there are no staged changes,
  the overlay is a no-op and the run continues from committed state.
- Nixbot evaluates the selected config file and recursively overlays a
  gitignored sibling local config when that file exists. The local path is
  derived by replacing the final `.nix` suffix with `.override.nix`, so
  `hosts/nixbot.nix` can be overridden by `hosts/nixbot.override.nix`. The local
  file should contain only partial machine-local overrides. Use `--no-override`
  to evaluate the selected config alone.
- `--ci-trigger` uses the checked-in config boundary on both sides: the remote
  request includes `--no-override`, and local discovery of `globals.ci.host`
  also ignores sibling `*.override.nix` files.
- Agent-run deploys should prefer `--no-rollback` during diagnosis so failed
  state remains inspectable. Finish with a fully successful deploy, or perform a
  deliberate rollback after the root cause is understood.
- Record per-host deploy duration when investigating deploy regressions. A
  sudden slowdown is a signal to inspect recent service or health-check changes
  before increasing timeout budgets.

## SSH transport rules

- Keep stdout and stderr separate for machine-readable remote helpers.
- Critical remote helpers should treat `/run/current-system/sw/bin` as the
  runtime contract instead of relying on ambient PATH.
- Safe idempotent remote operations may use bounded transport retries. Mutating
  steps should remain intentionally narrower to avoid duplicate side effects.
- Remote file installation should retry transport failures for temp allocation,
  copy, and install execution.
- Any future interactive remote sudo path must serialize TTY-owning SSH calls
  and restore the operator TTY state after each call and at cleanup.

## Deploy orchestration

- Host `skip = true` is a full orchestration exclusion. Such hosts may match a
  selector, but they are omitted from the runnable host banner and final summary
  and are not built, snapshotted, deployed, or health-checked.
- Host `deploy = "skip"` is narrower: the host stays buildable/evaluable, but
  nixbot must not touch the live target. Rollback snapshots and deploy/switch
  work are skipped because no activation can require rollback.
- A successful Compose image-acquisition step does not prove that a native
  Quadlet can pull its image at activation. A generation rollback also does not
  roll back application data: check the service and its data compatibility
  before treating a stateful rollback as recovery.
- `--restart-managed` / `NIXBOT_RESTART_MANAGED=1` is an explicit disruptive
  deploy mode for `run` or `deploy` with the `switch` or `test` goal. It
  bypasses host generation-match skipping without forcing Terraform, activates
  the selected closure, then invokes that closure's
  `podman-composectl
  restart-managed` before the normal health phase.
- Managed restarts operate on public systemd service facades, never private
  Compose or Quadlet runtime units. Declaratively running auto-start services
  always join an unconditional restart. Before selecting a manual service, the
  control plane waits within one bounded per-user deadline for any systemd job
  or transitional state to settle. A terminal failed service joins the
  unconditional restart, and an active service is conditionally restarted. The
  control plane re-observes conditional units before and after the unconditional
  recovery batch: a concurrent inactive stop is preserved, an early failed
  result joins that batch, and a final failed result fails closed. An initially
  inactive or masked-inactive service stays inactive. Unknown, incomplete, or
  unsettled runtime state also fails closed. Systemd propagates each
  public-facade operation through the backend-owned graph and preserves
  dependency ordering.
- A host without the managed-service control plane is an explicit no-op. A
  registry, user-manager, unit-inspection, settlement, or restart failure fails
  activation and enters the ordinary deploy rollback path. `--no-verify` retains
  its existing meaning and can still suppress the subsequent health phase.
- Snapshot work, deploy work, and rollback execution use the deploy parallelism
  budget within a dependency wave. Rollback execution walks dependency levels in
  reverse, so child/dependent hosts roll back before parents while hosts inside
  each rollback level can still fan out up to the deploy job limit.
- The control-plane unit consists of the controller followed by each distinct
  registry host. It defaults to the latest position allowed by the dependency
  graph for both build ordering and deploy waves. `NIXBOT_CONTROL_PLANE_FIRST=1`
  or `--control-plane-first` moves that complete unit to the front. Neither
  preference discards graph or parent edges.
- Nixbot evaluates the flake key `nixbot.deployDependencies` by default and
  merges its generated edges into inventory `deps`. A repository with a
  different output may override the key with `config.deployDepsKey`.
- Deploy parallelism defaults to 8 jobs per dependency wave. Rollback-snapshot
  and post-switch health-check work use a separate verify parallelism budget
  controlled by `--verify-jobs` / `NIXBOT_VERIFY_JOBS`, also defaulting to 16.
- `--no-verify` / `NIXBOT_NO_VERIFY=1` skips post-switch health checks only. It
  does not disable rollback snapshots while rollback remains enabled, so deploy
  failures can still roll back to the recorded pre-deploy generation.
- When rollback snapshots are enabled and `--force` is not set, snapshot result
  processing compares the recorded current generation to the built target
  generation. Matching hosts are recorded as deploy skips and are not scheduled
  into the deploy wave, so no switch preparation, activation, health check, or
  rollback is attempted for that no-op host. The per-host skip line is emitted
  through host log prefixing as `skip deploy: gen up-to-date`. If a deploy wave
  has no remaining changed hosts after this filtering, the deploy phase prints
  `Skipping: No changed hosts`.
- Parallel deploy waves fail fast after the first required host deploy failure:
  `nixbot` stops scheduling new hosts, terminates sibling deploy jobs that have
  not reached `switch-to-configuration`, and leaves sibling hosts that have
  already submitted activation to finish. Pre-activation siblings canceled this
  way remain built-only in the final summary rather than becoming independent
  deploy failures. Completed failed-host rollbacks and subsequent unwind
  rollbacks share the same deploy parallelism budget.
- Before activation, deploy jobs run the built target system's Podman Compose
  image-pull plan after the Nix closure has been copied to the target and before
  `switch-to-configuration` is submitted. The plan lives at
  `<system>/share/podman-compose/image-pulls.json` and is executed through
  `<system>/sw/bin/podman-compose-image-pull-all`. The plan is generated from
  compose-backed service metadata, so it does not require a separate host-local
  `imageTag` marker for deploy-time image pulls. This keeps remote image fetches
  out of activation and out of managed service start, while preserving the
  existing pre-activation cancellation behavior if a required host fails.
- Host builds first evaluate selected NixOS toplevel derivation paths through
  the host-scoped flake output `nixbot.plans.${host}.drvPath`. The build-plan
  phase checks a persistent source-snapshot cache, evaluates cache misses with
  bounded parallelism from `--build-plan-jobs` / `NIXBOT_BUILD_PLAN_JOBS`
  (default `auto`, calculated as online CPU threads divided by 2 plus 1), and
  writes the resulting per-host `.drv` paths into the run-local build-plan
  directory. The phase prints an immediate total duration after all selected
  hosts have a plan. Cache keys use `HEAD` plus `git write-tree`, so normal
  clean runs and `--dirty-staged` snapshots share the same source-identity
  model. The cache context is computed once in the parent before parallel
  fanout; host workers must not run Git index refreshes, because parallel
  `git update-index` attempts can contend on `.git/**/index.lock`. Plain
  unstaged `--dirty` runs skip the persistent cache because unstaged file
  contents are not represented by the index tree. If `nixbot.plans` is
  unavailable, the plan phase falls back to the compatible
  `nixosConfigurations.${host}.config.system.build.toplevel.drvPath` attr path.
  Per-host cache-miss progress is intentionally compact: the per-host prefix
  identifies the host, so the message body should stay `Evaluating..` instead of
  repeating the host name.
- Per-host build jobs then realize the precomputed `.drv^out` installable,
  preserving existing per-host logs, status files, result links, and
  remote/local build modes without re-evaluating host flake attributes. The
  overall build phase prints an immediate total duration after build jobs
  finish. Remote build-host jobs explicitly copy the planned derivation closure
  to the build-host store before realization so `--build-host` does not depend
  on per-host flake installable evaluation.
- Parallel build-plan workers disable Nix's SQLite flake eval cache to avoid
  contention; nixbot's persistent clean-worktree build-plan cache is the repeat
  run cache for this phase. Sequential build-plan evals can still use Nix's eval
  cache.
- Parallel host builds still disable Nix's flake eval cache for the per-host
  build commands to avoid SQLite cache contention; those commands should already
  consume build-plan `.drv^out` installables instead of host flake attributes.
- Before switching a host generation, deploy clears stale system-unit failed
  state and failed unit state for active managed user managers. The post-switch
  health check should fail the deploy on new system-unit failures, including
  Home Manager activation units, so self-target transport recovery cannot turn a
  partially failed switch into success just because `/run/current-system` points
  at the new generation. User-service failures should still be scoped to the
  deploy window, not stale display-session failures left behind by earlier
  compositor logout/login churn.
- Choose one owner for an exception:
  - For a unit you control, declare `rolloutHealth` on the service or its exact
    instance drop-in. The policy travels with that host generation.
  - For a unit you cannot modify, `hosts.<host>.healthCheck.ignore` in the
    Nixbot inventory remains a supported host policy. It takes a unique list of
    non-empty, whitespace-free unit names for the selected host (resolved by
    `resourceId`). The failed system-unit check compares the first field of each
    `systemctl list-units --failed` row by exact name. Matching rows are logged
    but do not fail that check. No globs or substring matching; user units,
    transitions, activation failures, and other hosts are unaffected.
- The `pvl-a1` candidate moves just the NVIDIA WMI backlight exception from
  inventory to `rolloutHealth = "ignore"` on the existing ASUS drop-in. Wire the
  module first; keep the marker and inventory removal together, and use a
  marker-aware controller for the first rollout without the entry. The sysfs
  skip condition is unchanged. See the
  [A1 incident and migration](pvl-a1-nvidia-wmi-backlight-health-2026-09.md).
- Post-switch health checks ignore transient failed Podman healthcheck runner
  units and instead query current Podman container health. The health check
  still fails immediately on ordinary failed system/user units and on Podman
  containers whose current health is `unhealthy`; containers still in `starting`
  are polled for a bounded window so healthcheck intervals do not trigger
  premature rollback. The wait budget comes from the maximum generated
  `systemd-user-manager` `timeoutReadySeconds` metadata on the host, so service
  modules own convergence policy instead of nixbot carrying a separate service
  timeout. If starting containers are present but no service-owned timeout
  metadata exists, the health check fails rather than inventing an unmanaged
  wait budget. Health-check failures are tracked separately in the final summary
  and roll back using health-specific rollback status buckets.
- Timer-owned system services that are already transitional when the health
  phase begins are observed but excluded from deployment settlement. This keeps
  unrelated maintenance such as an in-flight `fstrim.service` from consuming the
  service-owned readiness timeout. Other transitional system services and timer
  work that starts after the baseline snapshot still block normally, and
  failed-unit checks remain authoritative.
- Post-switch health checks require primary `nixbot@host` transport and use the
  parent-settle transport-preparation retry plus bounded SSH transport retry, so
  nested hosts that briefly close SSH during parent or guest reactivation do not
  get marked unhealthy before the service checks actually run. Health checks
  clear cached primary readiness for parented hosts before probing, because a
  pre-switch primary-ready cache entry or ControlMaster can be stale after
  parent and guest activation. Bootstrap fallback is for repair/deploy
  preparation, not steady-state health verdicts.
- After ambiguous SSH loss during a switch, Bash Nixbot polls the original
  attempt over the primary route. Success requires `/run/current-system` to
  match the exact candidate and a terminal result with `Result=success` and
  `ExecMainStatus=0`. Nixbot reads
  `/var/lib/nixbot/activation-results/<unit>.result` or, if the marker is
  absent, the loaded unit. A missing unit alone proves nothing. Only SSH setup
  failures classified as pre-admission get bounded submission retries.
- `az fleet status` reads the latest versioned native receipt, not Bash result
  markers. If the outcome is uncertain, stop and reconcile the exact attempt,
  unit state, running system and persistent profile. Do not replay the switch.
- Remote build-host store operations must use the same bounded transport retry
  policy. `nix build --store ssh-ng://...` can wrap an SSH timeout as a generic
  Nix failure instead of returning SSH's exit code 255, so retry classification
  must inspect the Nix stderr text for transport failures such as broken pipes
  or bad file descriptors.
- Deploys with non-local `--build-host` require a configured builder cache in
  `hosts/nixbot.nix`. The builder's Nix daemon signs locally built paths through
  host-side `nix.settings.secret-key-files`; local `nixbot` verifies the path is
  visible through the builder cache, distinct target stores pull that path from
  the cache, and local `nixbot` activates that exact path over the prepared
  target SSH context. A target that owns the builder store validates its exact
  closure locally and offline so a stale negative narinfo entry cannot mask a
  path the same store just built.
- Cache-pull transport to the target uses the prepared target transport retry
  path, while activation itself remains a single mutating operation. `nixbot`
  must not take ownership of builder signing commands.
- Automatic cache distribution uses the target as the canonical cache client for
  every distinct store, regardless of `proxyJump` or `proxyCommand`. A
  non-interrupt target-side copy failure falls back once to the signed local
  relay. Proxy metadata describes operator SSH reachability, not cache
  reachability in either network context. Explicit `cache` remains strict and
  outer-retried; explicit `local-copy` always uses the relay route for a remote
  target. A local self-target imports directly because the relay and target
  contexts are the same Nix client. The auto-mode fallback transition is a
  yellow warning because relay recovery remains in progress; only failure of the
  recovery path is terminal red.
- Direct store-path activation intentionally uses promote-after-success ordering
  for `switch` and `boot`: first run the target's `bin/switch-to-configuration`,
  then set `/nix/var/nix/profiles/system` to the target system with
  `nix-env --set` only if activation succeeds. This differs from
  `nixos-rebuild switch` and makes failed activation avoid promoting the system
  profile. Bare-metal hosts may run bootloader work during activation; hosts
  whose evaluated `config.boot.isContainer` is true must keep
  `NIXOS_INSTALL_BOOTLOADER=0`. For promote-after-success `switch`, the first
  activation must also keep `NIXOS_INSTALL_BOOTLOADER=0`; after profile
  promotion succeeds, bare-metal hosts run a separate
  `switch-to-configuration boot` so boot entries are generated from the promoted
  system profile.
- Transient activation scripts must be transported as single-line,
  POSIX-shell-safe commands, not as `bash -lc $'...'` multiline payloads. Decode
  the script inside the transient unit and run it with non-login Bash so
  `/etc/bash_logout` cannot inherit activation `set -u`. Because that runner is
  non-login, activation scripts must use explicit tool paths instead of relying
  on ambient `PATH`; post-activation profile promotion should use the target
  system's own `sw/bin/nix-env`.
- Boolean host classification evals must use `nix eval --json`, not `--raw`.
  Rollback snapshot files are data inputs: before rollback activation they must
  resolve to exactly one NixOS system store path, even if surrounding warning
  text was captured from a previous command.
- Activation admission uses the named `normal` and `rollback` modes. A usable
  current-generation `az-agent-generation-preflight` dispatcher owns admission
  when present; rejection is final. A broken registered interface must not fall
  back to legacy admission. A first normal deployment may introduce an incoming
  interface whose own pre-switch checks provide admission.
- Legacy rollback uses only the current generation's placement and projection
  validators. Missing validators with retained contract or agent evidence fail
  closed. Ordinary-host rollback is allowed only when current, incoming, and
  live config/state/runtime paths contain no host-agent authority evidence,
  including broken symlinks. Incoming validators cannot grant rollback
  authority.
- `[generation-admission] rejected-before-switch` means activation was rejected
  before changing the current generation. Preserve that classification through
  normal deployment and rollback instead of treating it as SSH recovery.
- Dry deploys may still evaluate and build systems, but prepared target commands
  must be printed instead of executed. This includes parent readiness
  reconcile/settle commands; do not let `--dry` run parent-side Incus
  reconciliation.
- Parent-host readiness failures must propagate real command failures; do not
  swallow exit status through Bash `if` compound semantics.
- Host selection and helper naming should keep classification side-effect free:
  `prepare_*` for setup, `resolve_*` or `evaluate_*` for classification.
- Avoid scalar `local -n` output helpers when stdout capture or shared prepared
  context is simpler and safer.

## Interrupt Handling

- `SIGHUP` stops local jobs and triggers cleanup. It does not cancel a
  target-side transient unit already submitted with `systemd-run --no-block`.
  The supervisor can finish and record the result without its SSH observer.
- Ctrl-C and `SIGTERM` are explicit cancellation requests. If no remote deploy
  activation is active yet, nixbot should clean up local jobs and exit
  immediately.
- Remote-store builds must own an interrupt trap inside the host-job shell that
  starts the background `nix build` and heartbeat. It is not enough for the
  top-level nixbot process to have a trap: Bash can defer a parent trap while it
  waits on a foreground host-job subshell, and a child shell without its own
  trap can keep printing remote-build heartbeats after Nix itself has already
  received Ctrl-C. The remote-store wrapper should treat `SIGINT`/`SIGTERM` as a
  first-class result, kill its heartbeat and command tree, and return the signal
  status without transport retries.
- Captured long-running commands must use the shared supervised runner instead
  of command substitution. This keeps the trap in the waiting shell, terminates
  the command process tree, restores the previous trap state, and propagates the
  signal exit code to callers.
- The first Ctrl-C or `SIGTERM` while remote deploy activation is active should
  stop scheduling new deploy work, wait for already-started deploy jobs to
  finish, then exit.
- By default, three Ctrl-C or `SIGTERM` signals at most three seconds apart
  request best-effort cancellation. For registered hosts, Bash Nixbot requests a
  nonblocking stop of `nixbot-switch-to-configuration-<run>-<host-hash>.service`
  and escalates to `SIGKILL` if still active after the grace period. This
  targets the base unit, not `-retryN` attempts or rollback units. Reconcile the
  actual attempt; cancellation does not prove it stopped.
- Serial and parallel deploys should both run host deploy work through the same
  supervised background-job path so cancellation behavior does not depend on
  `--deploy-jobs`.
- Target activation and rollback use per-run transient units for remote status
  ownership and bounded lifetime, but `switch-to-configuration` itself owns
  same-host activation serialization through
  `/run/nixos/switch-to-configuration.lock`. Nixbot must not wrap activation in
  its own persistent lock. If that native lock reports contention, nixbot should
  fail the deploy and print current nixbot activation/rollback units plus recent
  `switch-to-configuration` journal context.
- Cancellation cleanup should terminate local host-job process trees, then
  escalate to `SIGKILL` after a short grace window.
- Active deploy tracking should be file-backed and keyed by a
  collision-resistant digest of the host name, with the host name stored as file
  contents for remote cancellation commands.
- Cleanup should also terminate persistent SSH control-master processes rooted
  in the run-local SSH directory, because those can outlive the shell job that
  created them.
- Parent readiness output is summarized on the successful path: each parent
  group prints one `ok (Ns)` line after reconcile and settle complete. Slow
  successful phases and failures expand with phase, resource list, and timing.
- ANSI color is applied to per-host stage headers, log-line prefixes, and the
  run summary when stderr is a TTY and not in GitHub Actions log mode. Each host
  receives a stable palette color derived from an FNV-1a hash of its name for
  stage output, so the same host always uses the same color across runs.
  Rollback phase headers and prefixes use gray for all hosts so rollback output
  is visually distinct from deploy. In the summary, host names are not
  palette-colored: plain successful `ok` statuses are green, skipped and
  rolled-back host lines are gray, failed host lines are red, and optional
  failure/rollback lines are mild yellow. Terminal output may be colored, but
  persisted per-host diagnostic logs stay plain text. Set `NO_COLOR=1` to
  disable; set `NIXBOT_FORCE_COLOR=1` to force on (overrides `NO_COLOR`). Color
  is automatically suppressed in `gh`/`github-actions` log format.
- Host log prefixes are applied at stream boundaries. Helpers that may run
  inside an already-prefixed stream should emit raw lines through
  `host_log_filter`; the active prefix context suppresses redundant nested
  prefixes instead of cleaning them up after formatting. Prefixing also runs the
  compact console formatter first, so repeated Nix build lines such as
  `building '/nix/store/...drv'...` show as short `[build] <drv>` rows before
  the host prefix is added.
- Health-check success output is intentionally compact: the phase prints a short
  `Scanning..` line, each healthy host prints `[health-check] ok`, and there is
  no extra all-healthy footer.

## Timing Breadcrumbs

- The initial nixbot context should print the run start timestamp so a long
  captured log has an absolute anchor before the final summary appears.
- Build and deploy jobs should record per-host duration sidecars beside their
  status files and emit a small duration line when the job exits. This keeps
  timing correct for parallel jobs because each child process records its own
  elapsed time.
- The final summary should report wall-clock total time, build phase time, and
  deploy phase time. Build/deploy phase totals are operator wait time, not a sum
  of parallel host durations.

## Terraform dispatch

- `tf`, `tf-dns`, `tf-platform`, `tf-apps`, and `tf/<project>` should bypass
  host orchestration setup and go straight to the Terraform flow.
- Runtime secret loading should use the shared age-identity candidate list, not
  provider-specific special cases.
- Fresh worktrees expose stale Terraform lockfile state immediately, so deploy
  automation should keep `-lockfile=readonly` and fix lockfiles rather than
  mutating them during deploy.

## CI and CI host trigger model

- The GitHub Actions workflow is a thin launcher that warms the local runner,
  runs lint, and triggers the CI-hosted deploy flow.
- The CI host owns the persistent repo, store, and worktree state.
- CI host-triggered forwarding should use encoded argv transport. Legacy raw
  `SSH_ORIGINAL_COMMAND` parsing remains only as a narrow compatibility path.
- `--ci-trigger --dirty-staged` is an explicit payload transport, not just a
  forwarded flag: the operator side sends staged changes on stdin, and the CI
  host applies them with index updates inside the isolated run worktree.
- CI host-triggered operators are trusted deploy operators. If tighter SHA or
  ref policy is needed later, enforce it explicitly.

## Key rotation

- Overlap rotation is the default for SSH deploy keys.
- Keep design memory in `.agents/docs/notes/nixbot/key-rotation.md` and the
  step-by-step execution in the key-rotation playbooks.

## Source of truth files

- Locked AZ `pkgs/nixbot/` (Bash implementation, package and NixOS module)
- `lib/project.nix`
- `pkgs/tools/nixbot/nixbot.sh`
- `scripts/nixbot.sh`
- `hosts/nixbot.nix`
- `hosts/common/all.nix`
- `hosts/common/ci.nix`
- `.github/workflows/nixbot.yaml`

## Provenance

- This note replaces the earlier dated deploy, bootstrap, SSH, locking,
  Terraform, and review-followup notes from March and April 2026.
