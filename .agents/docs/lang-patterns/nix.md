# Nix

## Scope

- Apply these rules when editing `*.nix` files in this repo.

## Formatting

- The repo uses `alejandra` as the Nix formatter. Do not fight it — if alejandra
  reformats your code, accept the result.
- The formatter is authoritative for indentation, spacing, and brace placement.

## `inherit` conventions

- Do **not** use simple `inherit x;` for a single binding. Write `x = x;`
  instead. This repo prefers the more explicit and developer-intuitive form for
  single bindings, so `statix` `manual_inherit` (W03) is disabled.
- `inherit (source) x;` is also optional rather than required. This repo
  disables `manual_inherit_from` (W04) because we prefer whichever form is more
  intuitive in context: use `inherit (source) ...;` when it improves
  readability, and use `x = source.x;` when that is clearer.
- When two or more adjacent bindings are all self-assignments, combine them into
  a single `inherit`:

  ```nix
  # good — multiple self-assignments grouped
  inherit apps lint packages;

  # good — single self-assignment stays explicit
  build = build;
  wrangler-deploy = deployWrangler;

  # bad — single inherit adds noise
  inherit build;
  ```

- `inherit (source) x y;` is always fine — keep using it for destructuring from
  a source expression.

## `let` bindings

- Prefer `let ... in` for local bindings over deeply nested inline expressions.
- Avoid empty `let in` blocks — statix flags these (W02).
- Collapsible nested `let` blocks should be merged into one (W06).
- Keep a repeated attrset path in one place. For example, do not spread one
  `services.podman-compose.<stack>.instances.<name>` definition across multiple
  top-level merged blocks just to attach helpers later.
- If a module needs local helper logic such as `mkSecret`, `mkDirs`, or optional
  `envSecrets`, prefer top-level helper bindings or a local `let` around the one
  attrset that uses them, and keep that attrset together.
- Keep `age.secrets` as a trailing top-level attr when practical, rather than
  interspersing it between split helper blocks.
- For optional encrypted files, use `stack.secrets.tracked path name` as in
  `hosts/common/host-managed-tunnel.nix`. It returns a store path with the given
  name if the file exists, otherwise `null`.

## Function arguments

- Use `{ arg1, arg2, ... }:` destructuring for module and function arguments.
- Include `...` in module arguments to allow future extension without breakage.
- Do **not** use `_:` for NixOS module signatures. Use `{...}:` instead, even
  when the module does not reference any arguments. The linter (`statix`) has
  `empty_pattern` (W10) disabled to allow this. Reserve `_:` for lambda
  arguments that are genuinely unused, like `lib.mapAttrsToList (_: v: ...)`.
- Do not use `@` pattern binds (`args@{ ... }:`) unless you genuinely need the
  whole attrset. Prefer naming specific arguments.

## Module conventions

- NixOS modules follow the standard `{ config, lib, pkgs, ... }:` signature.
- Use `lib.mkEnableOption` for boolean service toggles.
- Use `lib.mkOption` with explicit `type`, `default`, and `description` for
  other options.
- Gate all side effects behind `lib.mkIf cfg.enable`.
- Prefer `lib.mkDefault` for defaults that hosts should be able to override
  without `lib.mkForce`.
- Boot activation must never be blocked by repo-owned module logic.
- Do not put network pulls, long waits, reconciliation loops, cleanup that can
  fail, or service-manager restarts on the boot activation path.
- If a module needs boot-time reconciliation or healing, run it later as a
  normal systemd unit after the machine reaches its normal userspace targets,
  not from `system.activationScripts` during `NIXOS_ACTION=boot`.
- `dry-activate` must stay non-mutating. If preview is useful, log what would
  happen without changing live service state or persistent stamps.
- Never use `exit` to “skip” a `system.activationScripts` snippet. Activation
  snippets are inlined into the top-level `/activate` shell script, so `exit 0`
  terminates the entire activation run, not just the current snippet. To skip a
  snippet, gate the snippet body with `case` / `if` and fall through normally.
- Use `exit 1` from activation snippets only when you intentionally want to fail
  the full activation. For local helper control flow inside a snippet, use shell
  conditionals or helper functions with `return`, not top-level `exit`.
- Prefer structuring non-trivial activation snippets as a shell function plus a
  single top-level call. That keeps control flow local, makes `return` usable,
  and avoids accidental termination of the full `/activate` script.

## Attrset style

- Use `rec { ... }` sparingly — it makes all bindings mutually recursive and can
  cause subtle infinite recursion. Prefer `let ... in { ... }` when only a few
  bindings need to reference each other.
- For overlays and package sets, `rec` is acceptable when the pattern is
  well-established in the repo.

## Path references

- Use relative paths (`./foo/bar.nix`) for imports within the repo.
- Use `lib.path.append` or string interpolation for computed paths.
- Do not use `<nixpkgs>` or other angle-bracket paths — the repo is flake-based.

## String interpolation

- Prefer `"${variable}"` over `("" + variable)`.
- Use multi-line strings (`'' ... ''`) for shell scripts and long text.
- Escape `${` inside multi-line strings with `''${` when you need a literal
  dollar-brace.

## Lists and attrsets

- Nix lists use spaces, not commas: `[ a b c ]`, not `[a, b, c]`.
- Parenthesize function applications when they are single list elements:
  `[(subDomain "chat")]`, not `[subDomain "chat"]`. The latter is two list
  elements: the function and the string.
- Attrset keys do not need quotes unless they contain special characters:
  `{ foo = 1; }`, not `{ "foo" = 1; }`.
- Use `//` for attrset merging. The right side wins on conflict.

## Conditionals

- Prefer `lib.mkIf` in module configs over inline `if ... then ... else`.
- Use `lib.optionalAttrs`, `lib.optionals`, and `lib.optionalString` for
  conditional attrset entries, list elements, and strings respectively.
- Avoid `if x == true` or `if x == false` — statix flags these (W01). Use `if x`
  or `if !x`.

## Common pitfalls

- `builtins.toJSON` on a derivation gives the store path, not the derivation
  attributes.
- Nix is lazy — unused attributes are never evaluated. Do not add defensive
  checks for attributes that may not exist unless they are actually accessed.
- `lib.mkForce` should be a last resort. If you find yourself using it, check
  whether the default should be `lib.mkDefault` instead.
- `with pkgs;` pollutes the scope and makes it hard to tell where a name comes
  from. Prefer explicit `pkgs.foo` or `let inherit (pkgs) foo bar; in ...`.

## Packaging conventions

- Every package `default.nix` is the canonical injectable build definition.
  `pkgs` is required; leaf packages do not import Nixpkgs or extend package
  sets. Root composition and child flakes own standalone package-set/context
  construction.
- Package constructors own intrinsic sibling dependencies. Declare them once in
  `default.nix` with `ab.package.withDeps`; do not rediscover siblings through
  repository package lookup or repeat dependency arguments in
  `pkgs/manifest.nix` / child flakes. Manifest dependency `args` and
  `packageArgsFor` are retired. Matching build identities require equal
  effective dependencies as well as source and package-set inputs.
- Bind package scopes through `core.packageScope` at composition boundaries;
  never duplicate the recursive `pkgs` / `ab` / `callPackage` binding.
  `ab.package.withDeps` resolves Nix paths only; derivations, `null` and other
  explicit values pass through unchanged. Construct argument-bearing overrides
  explicitly rather than relying on an attrset's `path` field.
- Set `meta.description` and `meta.mainProgram` on every package that produces a
  binary. `meta.mainProgram` is the standard Nix way to declare which binary a
  package provides — `lib.getExe` uses it.
- Sub-flake `flake.nix` files use `lib.getExe` (or `pkgs.lib.getExe`) to build
  app entries from the package, keeping the binary name in one place:

  ```nix
  # in the sub-flake
  apps.default = {
    type = "app";
    program = pkgs.lib.getExe build;
  };
  ```

- AZ’s `lib/core/packaging/apps.nix` builds root apps with `mkApp`, which reads
  `meta.mainProgram` and `meta` from the package:

  ```nix
  mkApp = pkg: {
    type = "app";
    program = "${pkg}/bin/${pkg.meta.mainProgram}";
    inherit (pkg) meta;
  };
  ```

- Do **not** duplicate binary paths or descriptions across layers. The
  `default.nix` package is the single source of truth — sub-flakes and root apps
  derive from it.

## Project `default.nix` / `flake.nix` split is intentional

For projects under `pkgs/**`, the asymmetry between `default.nix` and
`flake.nix` is a design constraint, not leftover ceremony:

- `default.nix` is the canonical injectable package implementation. It owns
  build logic, metadata, passthru exports, and intrinsic sibling dependencies
  through `ab.package.withDeps`. Root composition, child flakes, tests, and
  external callers must all converge on this constructor.
- `flake.nix` is the standalone/subflake loader boundary. Nix requires the
  top-level flake value and its `inputs` declaration to be literal syntax that
  the flake loader can inspect before evaluating outputs. Do not replace the
  whole file or its `inputs` with `import helper.nix`, generated indirection, or
  a function call.
- The child flake is intentionally mechanical. Its `outputs` may delegate to
  `lib/project.nix`, but package dependencies and package behavior must not
  migrate into the wrapper.
- Repetition of the small standard input declarations across child flakes is
  accepted because it preserves valid native flake semantics. Do not remove that
  repetition by hiding the flake/input attrsets behind an import.
- Repository subflake consumption such as `?dir=pkgs/<package>` is supported.
  Opening the package directory inside this repository also works because its
  repo-relative composition paths remain present. A physically detached copy of
  only the package directory is not currently self-contained.
- Any refactor of package composition must compare child input names and child
  package/app/check/dev-shell/NixOS-module output names before and after. A
  package that still builds can still have lost public passthru or module
  exports.

Z’s post-Phase-14 imported-whole-flake experiment violated the literal loader
constraint and was reverted. Do not retry that shape unless Nix itself changes
the flake-loader contract and the direct loader tests prove the new shape.

## Flake conventions

- The repo uses a single root `flake.nix` with sub-flakes under `pkgs/`.
- Sub-flake `flake.nix` files can export `packages`, `apps`, `checks`, and
  `nixosModules`.
- Use `.` for root-flake `nix build` and `nix run` examples (e.g.,
  `nix run .#lint`).
- For local repo flake refs in commands, use Git-aware forms such as `.` /
  `./subdir` / an absolute repo path. Agents must not use explicit `path:` flake
  refs for repo validation or builds.
- This rule also applies to wrapper entrypoints and helper scripts, not just
  human-facing examples. If a repo hook or script delegates to a repo flake
  command, keep the outer flake ref Git-aware as well:

  ```nix
  # good
  nix run .#lint
  nix shell --inputs-from "$repo_root" nixpkgs#jq
  nix flake check --no-build .

  # bad: pulls ignored/untracked working-tree content like target/, dist/, tmp/
  nix run path:.#lint
  nix shell --inputs-from "path:$repo_root" nixpkgs#jq
  nix flake check --no-build path:.
  ```

- In this repo, accidental `path:` use on wrapper entrypoints can make pre-push
  and similar workflows spend a long time copying ignored build output into the
  store.
- Lint evaluation is a no-IFD gate. The pre-push hook must invoke the outer
  `nix run .#lint` with `--option allow-import-from-derivation false`, and the
  lint script must propagate `allow-import-from-derivation = false` through
  `NIX_CONFIG` so root checks, parallel host evaluations, and child-package
  commands cannot use IFD. Keep both boundaries: an option applied only to the
  outer `nix run` is not inherited automatically by nested `nix` processes.
- If untracked files seem required for AI-driven validation, stop and make the
  state explicit first. Either stage/track the intended files when acceptable,
  validate the specific file or module directly without a flake `path:` ref, or
  ask the user. An absolute checkout path or explicit `git+file:///...` ref is
  Git-aware on the CLI. A bare path inside `builtins.getFlake` selects `path:`.
  Use `az.lib.repo.flake.self` for impure checkout self-references. From the
  repository root, file-based callers use
  `(import ./lib/inputs.nix).az.lib.repo.flake.self { repoRoot = ./.; }`. Do not
  use `path:` as the live-untracked escape hatch. See
  `.agents/docs/notes/tooling/ai-nix-evaluation-source-refs-2026-05.md`.
- Within this repo, prefer canonical package `default.nix` imports or root-flake
  wiring over local sibling flake inputs in child wrapper flakes. Relative local
  flake inputs are `path` inputs and will include untracked files, while
  absolute `git+file:///...` inputs are too host-specific to commit.
- Child flakes declare only inputs their build closure needs. `crane` is
  optional in the generic helper: Rust-building children supply it, while
  unrelated Go/Node/Python/static/shell children omit it. Ref maintenance
  synchronizes declared optional inputs, never inserts them or guesses build
  languages. Tests must supply each wrapper's actual declared input set, not
  silently rescue missing declarations with extra inputs.
- The root `flake.lock` is committed. Child locks are ignored local state.
  `scripts/update.sh --only-flake` updates the root lock, synchronizes retained
  wrapper refs, then refreshes existing child locks.
