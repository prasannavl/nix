# CrewAI on pvl-a1

[The A1 package list](../../../../hosts/pvl-a1/packages.nix) exposes the
[CrewAI](https://github.com/crewAIInc/crewAI) CLI. Models and credentials stay
runtime-owned; no host API key is required for the base install.

- NixOS 26.11: CrewAI 1.15.18 requires `aiosqlite~=0.21.0` but the package set
  provides 0.22.1. The existing `unstable` pin packages 1.15.45 with 0.22.1.
- CrewAI 1.15 splits the CLI from the framework. The top-level application has
  no `bin/crewai`; the CLI alone reports `unknown version` for the framework.
  Use `unstable.python3.withPackages` to include both and link only `bin/crewai`
  into the system profile. Keep the host's general Python environment separate.
- When revisiting the workaround, test the **host-selected** command with
  `crewai --help` and `crewai version`. The latter must report the framework
  version; `--version` checks only the CLI. Check the A1 toplevel as well.
