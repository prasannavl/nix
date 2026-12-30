# Independent AZ consumer

Author: @pvl · Co-authors: AI assistant · Owner: @pvl

Use one reviewed AZ revision for the library, CLI, agent and Bash Nixbot. Pvl
owns its lock, machines, packages, inventory, policy, credentials and deployment
decisions. Don't import Z, rebase the historical rename branch or refresh
unrelated inputs. AZ is public. Qualify the locked source separately from binary
substitution; never forward operator credentials to CI.

## Current state

All seven installed hosts run AZ agents without bridges. Preserve the installed
state roots and recovery pairs until a separate offline cutover. Production CI
is independent of the state move. Qualify runner dependencies without the
controller before testing restricted ingress. See the [live checklist](TODO.md),
[operator deployment](../../docs/playbooks/nixbot-deploy.md#routine-operator-deploy)
and [CI requirements](../../docs/playbooks/nixbot-deploy.md#production-ci).

## Original pilot boundary

- Manual, explicit selection only. No automatic master run or control-plane
  expansion. Keep X2, A1, L5 and both VKs on their current configurations.
- First `pvl-vlab` (nested VK), then `pvl-vlab-1` (X2-delegated VK-1). Check
  actual parent, storage, guest continuity and independent recovery.
- Compare old and candidate declarations and admission in both directions.
  Retain matching state and closures. No mixed writers, bootstrap fallbacks,
  state relocation or overriding a rejected switch. Unbound or polling owners
  require a separately qualified, pinned bridge under exclusion or coordinated
  cold maintenance. A profile rollback alone cannot restore an authority.
- Before advancing, verify running and persistent generations, installed
  endpoints, user holds, services, networking, guest identity and health.
