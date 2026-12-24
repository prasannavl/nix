# Independent AZ consumer

Author: @pvl · Co-authors: AI assistant · Owner: @pvl

Use one reviewed AZ revision for the library, CLI, agent and Bash Nixbot. Pvl
owns its lock, machines, packages, inventory, policy, credentials and deployment
decisions. Don't import Z, rebase the historical rename branch or refresh
unrelated inputs. Qualify private source access separately from cache access; do
not publish the dependency or grant untrusted jobs access.

## Current state

All seven installed hosts run AZ agents. The temporary bridge outputs have been
retired. See
[operator deployment](../../docs/playbooks/nixbot-deploy.md#routine-operator-deploy)
for the direct route and the controller's private source requirement.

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
