# Repository Module Composition

## Scope

Use this pattern when a repository or one of its stacks must compose a generic
package-owned NixOS module with repository-specific policy. It provides one
declarative root boundary without turning `extraCommonModules` into an
unstructured list of package adapters.

## Contract

From the repository root, pass the AZ library to the configuration manifest:

```nix
repositoryConfig = import ./config {ab = az.lib;};
```

Pvl’s `config/default.nix` registers the AZ agent module path in
`ab.repo.config`:

```nix
modules.repo.az-agent = ab.services.modules.azAgent;
```

Registration makes the module available. `hosts/common/all.nix` sets
`services.abird.az-agent.enable = lib.mkDefault true;`.

The optional `modules.repo` field contains modules that are safe to evaluate for
every system assembled by the repository. Omit it when empty.
`modules.stacks.<name>` contains adapters that are evaluated only for that
concrete stack. Keep the registry declarative: do not put inline modules,
package results, root outputs, or condition functions in it.

Do not put module paths or functions in stack definitions or concrete stack
values. Stacks remain data-shaped because service placement, host-management,
serialization, and cross-stack consumers inspect them as data.

## Canonical selection

AZ’s `mkNixosSystem` calls `repoModules.modulesFor stack`. For a concrete stack,
the selector combines the validated registry entries in this order:

```nix
builtins.attrValues registry.repo
++ builtins.attrValues (registry.stacks.${stack.name} or {})
```

Use the canonical `stack.name`, never a host name, placement name, or the
attribute key used by a caller. Placements therefore inherit the module set of
their owning stack.

A direct call to the low-level module selector with no stack receives repository
modules only. Deployable hosts pass an explicit stack; stack-independent images
and installers pass `null` and receive repository modules only. Repository
modules precede selected stack modules for stable diagnostics, but list order is
not an override mechanism. Modules must express precedence with the NixOS module
priority functions.

Shared repository data is available as `repository.shared` and never enters the
module selector. The stack catalog and module-registration keys therefore need
no reserved aggregate name.

## Ownership layers

- A generic package and its generally safe module remain in the package's
  `default.nix` and `passthru.nixosModule`. The package manifest registers the
  generic package, not a repository-specific specialization.
- The `modules` attribute in `config/default.nix` owns repository and stack
  registration only.
- A registered adapter owns repository- or stack-specific composition of the
  generic package facility.
- Host modules own service enablement. Registration must not silently enable a
  service unless enabling it is itself an explicit stack-wide policy.

Package-owned generic modules may continue to be available to every host.
Repository and stack adapters must enter through `repositoryConfig.modules`, not
through a growing `extraCommonModules` argument.

## NATS stream-set example

`pkgs/support/nats-streams/default.nix` provides the generic `mkStreamSet`
factory. For a stack-specific stream set, register the adapter path under
`modules.stacks.<name>` in `config/default.nix`. Only that stack evaluates the
adapter; its hosts still own enablement.

The generic stream-set ensure unit owns creation, not destructive migration. An
existing stream must match its declared subject, file storage, work-queue
retention, and maximum-consumer contract. Drift fails closed with the observed
configuration so an operator can reconcile data-bearing stream changes
explicitly. Creation is allowed only after a successful JSON stream listing
establishes absence; authentication, transport, malformed responses, and other
lookup failures stop without mutation.

## Validation

The shared resolver must fail closed:

- Accept only the top-level `repo` and `stacks` fields.
- Require `repo` and every `stacks.<name>` value to be named attribute sets of
  existing module paths.
- Reject inline functions, inline module attrsets, derivations, and missing
  paths.
- Require every declared stack key to exist in the canonical stack registry.
- Require every non-null runtime stack to have a known `stack.name`.
- Reject duplicate logical names between `repo` and a stack, and reject a module
  path registered more than once anywhere in the registry.
- Select modules in sorted logical-name order for deterministic evaluation and
  diagnostics.

Tests must cover repository-only selection, exact stack selection,
placement-to-stack selection, cross-stack non-leakage, unknown stack names,
unsupported fields, missing paths, and duplicate paths. Repository tests must
additionally prove that stack-specific options appear only on their intended
stacks and that existing generated services retain their package, environment,
secrets, and systemd semantics.

## Evaluation and cycle boundaries

Registry entries are paths so selecting them does not evaluate packages or flake
outputs. AZ supplies adapters with `ab`, `repoPkgs`, `stack`, `repository`,
`inputs`, and `system` through `specialArgs`. `lib/flake/host.nix` in AZ builds
`repoPkgs` with `core.packageScope` using the selected host’s Nixpkgs and
overlays, without depending on a root output.

Use `repoPkgs` when an adapter must construct a package-specialized module. The
ordinary NixOS `pkgs` argument comes from `config._module.args`; forcing it
while the module system is still collecting imports or option shape creates a
configuration fixed-point recursion. Host modules may still extend
`nixpkgs.config` later, so adapters should keep their composition-time package
requirements input-set-owned and explicit.

Adapters must not reference `packageOutputs`, `rootLib.nixosModules`,
`nixosConfigurations`, or another root flake output. Those references can form a
root-output cycle or bind a service to the flake evaluation system instead of
the consuming host. Avoid importing a generic package-owned module twice; an
adapter should instantiate a distinct specialization from the generic factory.

## Current landing

Pvl’s `lib/root.nix` imports `../config` with `ab = az.lib` and passes the
result as `fleet.config` to `ab.mkFlake`. AZ’s `lib/flake/systems.nix` passes
`config.modules` and the effective stacks to `ab.repo.modules`. The former
`lib/stacks/modules.nix` transition path and explicit root `repoModules`
argument are removed, leaving one effective source of module composition. Keep
manifests pointed at generic package defaults while registering repository
specializations through this boundary.
