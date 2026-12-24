# 2026-w52-az-consumer

Base: `678ab4ad0`

## Committed

None.

## Uncommitted

- [x] Consume AZ `98888f0d1` for the framework, agent, CLI and Bash Nixbot.
      Retire the local providers and temporary placement staging. Keep Pvl
      policy, existing state roots and all prior input pins. Dispatch manually,
      dry by default; no push trigger in this candidate.
- [ ] Rebuild the approved signed local candidate and verify the exact revision
      before maintenance. No push or publication.
- [!] No live switch or ordinary rollback. Pilot and guest downtime approved;
  require exclusive maintenance and an isolated rehearsal of restoring software
  and state together. See the
  [deployment playbook](../../docs/playbooks/nixbot-deploy.md).
- [ ] Verify Vlab and nested VK first. Only after acceptance, advance to Vlab-1;
      its stop unit can stop delegated VK-1 on X2.
- [ ] Qualify private source access on a clean reader and controller, and
      resolve distribution for the public repo before landing. Separate approval
      for other hosts, controller and CI restoration.

## Tests and verification

- [x] Read-only `nixos-version --configuration-revision` and installed JSON: all
      seven on `678ab4ad0`, schema-3 placement and empty staging registry. Both
      pilot system profiles and init links match current systems; booted
      generations differ. Neither pilot had job data or holds. Both VKs running.
      A1 already degraded (automatic-timezoned).
- [x] Local worktree: `nix eval` without IFD forced all 49 x86_64-linux check
      derivations; `nix build --no-link` passed 47 selected checks including AZ
      tools, child parity, Incus, Podman, service moves and GC. Offline Rust
      shell Cargo metadata resolved the three remaining workspace members.
      Cloudflare validation and Prism binary checks evaluated only.
- [x] Scoped Alejandra, deadnix, statix, ShellCheck, shfmt, actionlint and
      `git diff --check` passed. File-based pins, isolated installer source
      validation and opt-in check evaluation passed (not extended builds).
- [x] Local system builds, Vlab then Vlab-1: resource IDs, backup paths, Incus
      helpers and guest restart triggers match the installed systems. Both
      candidates have a bound AZ agent and register `serviceMoves`.
- [x] No Pvl manager registration, common publication lock, local-run journal or
      installed workflow store found in the inspected paths. L5's separate user
      journal belongs to another repo and remains pinned. Do not infer absence
      in private accounts from an unprivileged check.
- [x] Each pilot: retained 28 Nixbot result/log pairs. Restored eight agent
      directories and three empty locks in networkless tmpfs. Configured status
      v3, hold list and candidate self-admission passed; no inode replacements
      or second state root. Not a guest restore.
- [!] X2 Incus console access verified. No Incus backups or snapshots of either
  pilot root or custom state volume observed. Vlab-1 also mounts the X2
  delegation; isolate this from restoration tests.
- [!] AZ unit handoff rejected both running pilots: active
  `abird-host-agent-desired-resource-states.path`. Neither predecessor has the
  current dispatcher or binding. Restoring either unbound predecessor would fail
  the reverse binding check. No activation or rollback attempted.
- [ ] Signed-candidate verification, cold recovery and live health checks
      outstanding. Full fleet lint and flake check not run.
