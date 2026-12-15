# Language guidance in AGENTS.md

The eleven current root `AGENTS.md` files use two sections:

- **Common:** shared repo policy and a language/tooling subsection. Keep the
  shared text identical; include only tooling blocks that apply. Design, batch
  validation and avoiding overengineering belong in Shared conventions;
  project-specific gates stay local.
- **Repository:** local constraints and a language/tooling subsection for
  toolchain selection, component boundaries and validation commands. Local
  worktree restrictions still apply.

| Shared tooling block    | Repositories                                                                       |
| ----------------------- | ---------------------------------------------------------------------------------- |
| Nix store hygiene       | All eleven                                                                         |
| Rust / Cargo cache      | `nix`, `z`, `aw`, `dotlink`, `zerogravity`, `craneberry`, `agentc` extensions only |
| Pinned `dev.nix` entry  | All eleven                                                                         |
| Stateless linked builds | All except `alaya`, subject to local checkout restrictions                         |

`aw`, `dotlink` and `zerogravity` use their single primary checkout for routine
work. Their common tooling does not authorize additional checkouts. For
permitted linked builds, root shell entry and `worktree exec -- COMMAND` resolve
the current Git worktree automatically. Explicit `worktree prepare [checkout]`
is optional. Standalone projects carry their own tooling, not an infrastructure
flake dependency.

In the monorepos, agentc and Craneberry the helper discovers independent Cargo
projects from adjacent `Cargo.toml` and `Cargo.lock` files in the live checkout.
No Nix workspace list. A linked checkout mirrors each workspace's relative
`target` path below `<primary>/.cache/build/<git-id>/cargo/` for multi-workspace
builds. Fixtures, vendored dependencies and ignored scratch are not projects.

`opcode`, `alaya`, and both p7 GNOME extensions have no Cargo guidance. The
extensions use GJS at runtime and Deno for tests, not Node installs. `alaya`
uses Bun, not Node. Check owned manifests and actual build entry points before
changing applicability; vendored manifests are not enough. No generator was
found in these repositories.
