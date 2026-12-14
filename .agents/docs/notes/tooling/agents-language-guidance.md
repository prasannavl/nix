# Language guidance in AGENTS.md

The eleven current root `AGENTS.md` files use two sections:

- **Common:** shared repo policy and a language/tooling subsection. Keep the
  shared text identical; include only tooling blocks that apply. Design, batch
  validation and avoiding overengineering belong in Shared conventions;
  project-specific gates stay local.
- **Repository:** local constraints and a language/tooling subsection for
  toolchain selection, component boundaries and validation commands. Local
  worktree restrictions still apply.

| Shared tooling block   | Repositories                                                                       |
| ---------------------- | ---------------------------------------------------------------------------------- |
| Nix store hygiene      | All eleven                                                                         |
| Rust / Cargo cache     | `nix`, `z`, `aw`, `dotlink`, `zerogravity`, `craneberry`, `agentc` extensions only |
| Pinned `dev.nix` entry | `z`, `craneberry`, `alaya`                                                         |
| Linked-build helper    | `z`, `craneberry`                                                                  |

`opcode`, `alaya`, and both p7 GNOME extensions have no Cargo guidance. The
extensions use GJS at runtime and Deno for tests, not Node installs. `alaya`
uses Bun, not Node. Check owned manifests and actual build entry points before
changing applicability; vendored manifests are not enough. No generator was
found in these repositories.
