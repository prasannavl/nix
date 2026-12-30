# Nix

This is the nix driven monorepo, organized as small modules and composed via
`flake.nix`.

## Layout

- `flake.nix`: flake inputs and system definition.
- `pkgs/`: repo-local runnable source trees; each package owns its own flake and
  is aggregated into top-level flake outputs such as `.#example-hello-rust`,
  `.#cloudflare-apps`, `.#cloudflare-apps-deploy`, or package-local child-flake
  entrypoints such as `./pkgs/cloudflare-apps/llmug-hello#wrangler-deploy`.
- `pkgs/examples/`: example packages used as reference implementations and test
  beds for package patterns.
- `lib/ext/`: standalone derivation definitions consumed by overlays and helper
  scripts.
- `hosts/<host>/default.nix`: host-specific system definition and module
  imports.
- `users/pvl/default.nix`: Base user + Home Manager module builder for `pvl`.
- `inputs.az.lib`: shared framework. The public `github:abird-ai/az` input
  supplies the library, `az-cli`, `az-agent` and Bash `nixbot` at one locked
  revision. Fetching it does not require SSH credentials.
- `lib/`: repository composition and policy. `lib/root.nix` assembles the root
  outputs; child flakes use `lib/project.nix` to build packages with `pkgs` and
  `ab`.
- `lib/overlays/`: custom overlays used by the system.
- `hosts/nixbot.nix`: deploy mapping, either a plain Nix attrset or a function
  that receives `{ stacks = ...; }` from repository composition.
- `data/secrets/default.nix`: agenix recipients map for `*.age` files.

## Services

The repo has three service models, each documented in detail under `docs/`.

### Native Services (`docs/services.md`)

The default model for turning repo packages into system services. Stick to the
simplest native Linux patterns:

- Package lives in a package-local `default.nix` under `pkgs/`.
- Package-local `flake.nix` exports a `nixosModules` entry.
- Host enables the service with `services.<name>.enable = true`.
- The module defines plain `systemd.services` and, when scheduled,
  `systemd.timers`.
- No repo-specific service abstraction — NixOS modules plus systemd units are
  the framework.

Reference example: `pkgs/examples/hello-rust/flake.nix`.

### Podman Compose (`docs/podman-compose.md`)

Container workloads run as rootless Podman compose stacks managed by a shared
NixOS module:

- AZ's `mkFlake` binds Podman, nginx and tunnel projections to the host
  registry. Pvl owns instance policy.
- Deploy-time orchestration uses native `systemd.user` services, generated
  managed/ready targets, and NixOS' user-unit switch logic.
- Hosts declare stacks under `services.podman-compose.<stack>` in a host service
  module, commonly `hosts/<host>/services.nix` or
  `hosts/<host>/services/default.nix`.
- Compose content can be a Nix attrset, inline YAML, a file path, or a staged
  directory tree.
- Lifecycle tags (`bootTag`, `recreateTag`, `imageTag`) drive deploy-time
  actions such as restart, force-recreate, and image pull.
- `exposedPorts` metadata auto-derives firewall rules, nginx reverse-proxy
  config, and Cloudflare Tunnel ingress.
- Secrets are injected via file-backed `envSecrets`.

### Incus Guests (`docs/incus-vms.md`)

VM and container guests run under Incus with a shared declarative lifecycle
module:

- Parent host orchestration lives in `hosts/<parent-host>/incus.nix`.
- `lib/incus.nix` binds the default images to the lifecycle module in
  `ab.runtime.incus.nixos`.
- The selected machine profile under `lib/profiles/` configures guest bootstrap.
- `lib/images.nix` publishes both base images using `ab.runtime.incus.images`.
- Guests are declared under `services.incus-manager.<project>.instances.<name>`.
- Machines can use the shared default image or point at per-machine image
  overrides.
- Lifecycle tags (`bootTag`, `recreateTag`, `imageTag`) control guest
  stop/start, delete/recreate, and declared image re-import.
- Config-hash changes and non-disk device changes trigger automatic guest
  recreate; disk devices sync in place.
- After bootstrap, guests become normal `nixbot` deploy targets.

### Guiding Principle

Prefer the native operating model of each tool — systemd for services, Podman
for container workloads, Incus for guests — and define consistent patterns and
naming conventions on top rather than inventing repo-specific abstractions.

## Hosts (`docs/hosts.md`)

This repo manages NixOS hosts **agnostic of where they run**. A host can be a
physical machine, a VM on any hosted provider (GCP, AWS, Hetzner, etc), an Incus
container on a local server, laptop, edge device or anything that boots NixOS.
The repo does not encode provider-specific logic at the host level — all hosts
are first-class citizens regardless of their backing infrastructure.

- Each host is a directory under `hosts/<host-name>/` with a `default.nix` entry
  point that imports the appropriate profile and host-specific modules.
- Profiles under `lib/profiles/` provide layered baselines (`core.nix` for
  headless, `all.nix` for desktop, `incus-lxc.nix` for containers).
- Device modules under `ab.system.hardware.devices` encode physical hardware
  quirks.
- `hosts/default.nix` registers every host into `nixosConfigurations`.
- `hosts/nixbot.nix` maps deploy targets, SSH routing, and ordering.
- The same deploy flow, secret model, and module composition apply whether the
  target is a laptop, a cloud VM, or a nested Incus container.

## GitHub Actions Deploy

Workflow: `.github/workflows/nixbot.yaml`.

- Production is paused pending
  [CI qualification](.agents/docs/playbooks/nixbot-deploy.md#production-ci).
  Manual dispatch on `master` only, dry by default. No run on push.
- `hosts` is required. Select exact names, `all`, globs, or `-` exclusions such
  as `all,-pvl-a1`.

The runner resolves the locked inputs and runs lint before calling the
configured CI host via the packaged `nixbot` entrypoint with `--ci-trigger`.

Security note: deploy does **not** SCP/upload a script to CI host at runtime.
The CI host forced-command key is restricted directly to the packaged `nixbot`
command from the locked AZ package, so CI/local trigger only invokes that
allowed command.

## Deployment

High-level architecture:

- GitHub Actions connects to the configured CI host using a restricted ingress
  key and forced command (`ssh-gate`).
- CI host runs the packaged `nixbot` command directly from the Nix store to
  build/deploy selected NixOS hosts.
- Deploy SSH key material is stored as age-encrypted secrets in
  `data/secrets/*.age`, with bootstrap and rotation rules documented in
  deployment docs.

Deployment-specific architecture, key model, bootstrap flow, rotation procedure,
and operational notes are documented in:

- `docs/deployment.md`
- `docs/nixbot-security-trust-model.md`

Primary files for deployment are:

- `hosts/nixbot.nix` (deploy target mapping/defaults)
- `lib/root.nix` and `lib/project.nix` (AZ consumer, matched products)
- `pkgs/tools/nixbot/nixbot.sh` (existing controller re-execution path)
- `hosts/common/all.nix` and `hosts/common/ci.nix` (host-side policy)

All seven hosts run AZ agents. Use the
[native operator procedure](.agents/docs/playbooks/nixbot-deploy.md#routine-operator-deploy)
for reviewed switches. Bash Nixbot remains installed on the controller but is
not qualified for bound activation. Never switch launchers to bypass a refusal.

### GitHub API Authentication

To reuse the credential already stored by GitHub CLI, populate `GH_TOKEN` in the
current shell with:

```bash
export GH_TOKEN="$(gh auth token --hostname github.com)"
```

Nixbot automatically exports the resolved token as `GITHUB_TOKEN` for GitHub API
consumers and appends it to Nix's `access-tokens` through the inherited
`NIX_CONFIG`. Existing Nix configuration remains in effect, and the token is not
written to the repository or Nix store. `GITHUB_TOKEN` can be supplied directly
and takes precedence when both variables are set.

## Deploy Actions

`nixbot` supports multiple top-level actions:

- `deps`: enter the pinned nixbot runtime shell, verify the required toolchain,
  and exit
- `check-deps`: verify the required toolchain is already available in the
  current environment and exit
- `--list-hosts`: list selected deploy hosts using the same ordered host block
  shown in the run banner, then exit
- `run` (default full workflow): build/deploy flow with optional TF phases
- `deploy`: host build and deploy only
- `build`: host build only
- `dev-build`: local host build only, writing `result-dev/<host>` links into the
  current repo checkout as temporary GC roots
- `tf`: all Terraform phases (tf-dns, tf-platform, tf-apps)
- `tf-dns`: Cloudflare DNS only
- `tf-platform`: Cloudflare platform resources only
- `tf-apps`: Cloudflare Workers/package deployments only

## OpenTofu

Infrastructure managed outside NixOS modules lives in `tf/`.

- `tf/`: Terraform/OpenTofu project container.
- `tf/cloudflare-dns/`: pre-deploy Cloudflare DNS OpenTofu project.
- `tf/cloudflare-platform/`: Cloudflare platform OpenTofu project for non-app
  resources.
- `tf/cloudflare-apps/`: post-build Cloudflare Workers/package OpenTofu project.
- `tf/modules/cloudflare/`: Cloudflare module implementation shared by the
  phase-specific projects.
- `tf/README.md`: Terraform project layout docs.
- `nixbot tf-dns|tf-platform|tf-apps`: runs the phase-specific OpenTofu projects
  locally or through the CI host-trigger path used by `nixbot`. Project
  discovery is suffix-based, so future `tf/<provider>-dns`,
  `tf/<provider>-platform`, and `tf/<provider>-apps` projects participate
  automatically.
- `.github/workflows/nixbot.yaml`: can dispatch the same CI host-based
  build/deploy flow and the standard Terraform phase actions only; it does not
  expose per-project `tf/<project>` actions.
- Terraform credentials can be stored as repo-managed age secrets under
  `data/secrets/cloudflare/*.key.age`; the phase-specific OpenTofu actions
  decrypt them on demand using the existing CI host age key.

## Deploy Ordering

- `nixbot run` runs Cloudflare in phases: `tf-dns`, `tf-platform`, host
  build/deploy, then `tf-apps`.
- `nixbot tf` runs the Terraform phases only: `tf-dns`, `tf-platform`, then
  `tf-apps`.
- `hosts/nixbot.nix` may declare per-host `deps = [ ... ];` for build/deploy
  ordering.
- All selected hosts are built before deploy starts.
- Build parallelism: `NIXBOT_BUILD_JOBS` / `--build-jobs`. When build jobs is
  greater than `1`, `nixbot` disables Nix's flake eval cache for per-host build
  and output-path evaluation commands to avoid parallel SQLite cache contention.
- Deploy parallelism: `NIXBOT_JOBS` / `--deploy-jobs` (default: `16`) for deploy
  work and rollback execution.
- Verification parallelism: `NIXBOT_VERIFY_JOBS` / `--verify-jobs` (default:
  `16`) for rollback snapshots and health checks.
- The control-plane unit is the controller followed by each distinct registry
  host. It runs last by default for both build ordering and deploy waves.
- `NIXBOT_CONTROL_PLANE_FIRST` / `--control-plane-first` moves that same unit to
  the front. Declared dependency and parent edges remain authoritative, so
  prerequisites still run before the controller when required.
- Deploy derives dependency waves from `deps`.

## Repository maintenance

Run `nix run .#update -- --report` to inspect flake inputs, external sources and
container image pins without updating them. The installed task selects the
current checkout or `--repo PATH`; `./scripts/update.sh --report` selects its
own checkout. Both use AZ’s update task, with Pvl policy and the image query
bound by `lib/project.nix`.

## Package Conventions

Package and child-flake conventions are documented in
[`docs/flake-package.md`](./docs/flake-package.md).

## Contributing

We build Nix in the open and would love your ideas, architectural challenges,
research, and focused improvements. See [CONTRIBUTING.md](CONTRIBUTING.md) for
the best ways to take part, including the development and lint workflow.

## AI disclosure

**Human-centric design. AI-centric implementation.** Nix is built with extensive
AI assistance for research, code, tests, and documentation. We believe the best
software comes from human-led design and AI-assisted implementation: humans own
the architecture, priorities, and acceptance criteria, while AI helps implement,
test, and iterate. We don't hand direction to autonomous models or claim every
generated line is manually reviewed — correctness rests on explicit designs,
reproducible tests, and continuous validation.

## License

[MIT](LICENSE) © 2026 Prasanna Loganathar. Third-party libraries and assets
retain their respective licenses.
