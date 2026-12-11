#!/usr/bin/env bash
set -Eeuo pipefail

##### Nixbot Deploy #####

RUNTIME_SHELL_FLAG="${NIXBOT_IN_NIX_SHELL:-0}"
readonly NIXBOT_VERSION="2026.07.23"
readonly NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE_FALLBACK="/run/current-system/sw/bin/incus-machines-reconciler{resourceArgs}"
readonly NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE_FALLBACK="/run/current-system/sw/bin/incus-machines-settlement --timeout {timeout}{resourceArgs}"
readonly NIXBOT_SSH_KEYSCAN_TIMEOUT_SECS="${NIXBOT_SSH_KEYSCAN_TIMEOUT_SECS:-5}"
readonly NIXBOT_DEFAULT_CONFIG_PATH="hosts/nixbot.nix"
readonly NIXBOT_DEFAULT_DEPLOY_DEPS_KEY="nixbot.deployDependencies"

readonly -a NIXBOT_RUNTIME_INSTALLABLES=(
	nixpkgs#age
	nixpkgs#cloudflared
	nixpkgs#coreutils
	nixpkgs#findutils
	nixpkgs#gawk
	nixpkgs#getent
	nixpkgs#gnugrep
	nixpkgs#gnused
	nixpkgs#git
	nixpkgs#inetutils
	nixpkgs#iproute2
	nixpkgs#jq
	nixpkgs#nix
	nixpkgs#openssh
	nixpkgs#opentofu
	nixpkgs#procps
	nixpkgs#util-linux
)
readonly -a NIXBOT_RUNTIME_COMMANDS=(
	nix
	age
	awk
	base64
	cloudflared
	cut
	date
	find
	flock
	getent
	git
	grep
	hostname
	id
	ip
	jq
	mkdir
	mktemp
	nproc
	pgrep
	ps
	readlink
	rm
	sed
	sha256sum
	sort
	ssh
	scp
	ssh-keyscan
	ssh-keygen
	stty
	timeout
	tofu
	tr
)
readonly NIXBOT_SSH_ARGV_PREFIX="__nixbot_argv64"
# Shared with abird-host-manager (tests/fixtures/build-strategies.json).
# Consumed by the cross-frontend contract test; Rust owns this rejection.
# shellcheck disable=SC2034
readonly NIXBOT_AGENT_CI_DEFERRED="independent agent CI observer ownership is not available yet; use a foreground controller profile or --strategy=nix"

usage() {
	local usage_text=""

	# Argument help can run before the runtime shell supplies coreutils.
	IFS= read -r -d '' usage_text <<'USAGE' || true
Usage:
  nixbot
  nixbot <deps|check-deps|version>
  nixbot repo sync
  nixbot --list-hosts [--group <group>] [--host <host>|--hosts "host1,host2|all|-host"] [--config <path>] [--config-override <path>] [--no-override] [--route <auto|default|cf|ts>] [--control-plane-first]
  nixbot --list-groups [--config <path>] [--config-override <path>] [--no-override]
  nixbot <run|deploy|build|dev-build|tf|tf-dns|tf-platform|tf-apps|tf/<project>|check-bootstrap|clean> [--sha <commit>] [--group <group>] [--host <host>|--hosts "host1,host2|all|-host"] [--require-hosts "host1,host2"] [--nix-config <name>] [--goal <goal>] [--strategy <auto|nix|agent>] [--build-host <local|host>] [--build-host-deploy-mode <auto|cache|local-copy>] [--build-cache-url <url>] [--build-cache-host <host>] [--build-plan-jobs <n|auto>] [--build-jobs <n>] [--build-logs] [--deploy-jobs <n>] [--deploy-jobs-per-domain <n>] [--verify-jobs <n>] [--clean <auto|all>] [--force] [--restart-managed] [--bootstrap] [--control-plane-first] [--skip-global-lock] [--dirty] [--dirty-staged] [--dry] [--no-override] [--config-override <path>] [--route <auto|default|cf|ts>] [--no-rollback] [--no-verify] [--prefix-host-logs] [--log-format <auto|gh|plain>] [--user <name>] [--ssh-key <path>] [--operator-user <name>] [--operator-key <path>] [--bootstrap-key <path>] [--known-hosts <contents>] [--config <path>] [--age-key-file <path>] [--discover-keys[=auto|on|off]] [--repo-url <url>] [--repo-path <path>] [--use-repo-script] [--ci-check-ssh-key-path <path>] [--ci-trigger] [--ci-host <host>] [--ci-user <user>] [--ci-ssh-key <key-content>] [--ci-known-hosts <known-hosts-content>]
  nixbot --clean[=auto|all] [--dry] [--ci-trigger] [ci/auth/config options]
  nixbot tofu <tofu-args...>

Dependency Actions:
  deps            Enter the nixbot runtime shell, verify tools, and exit.
  check-deps      Verify required commands in the current environment.
  version         Print the nixbot script version and exit.

Repository Actions:
  repo sync       Refresh the configured managed repository mirror in place.

Workflow Actions:
  run             Run the full workflow.
  deploy          Run host build and deploy.
  build           Run host build only.
  dev-build       Build hosts into repo-local result-dev/<host> GC-root links.
  tf              Run all Terraform phases.
  tf-dns          Run the DNS Terraform phase.
  tf-platform     Run the platform Terraform phase.
  tf-apps         Run the apps Terraform phase.
  tf/<project>    Run one configured Terraform project.
  check-bootstrap Run bootstrap checks.
  clean           Clean operator-machine nixbot runtime and diagnostic dirs.

Local Wrapper Action:
  tofu            Run local OpenTofu in the nixbot runtime shell.

Workflow Selection Options:
  --list-hosts     List selected hosts and routing provenance
  --list-groups    List configured nixbot groups
  --group          Deployment workflow group(s); repeatable and comma/space-separated.
                   Groups select hooks/tools and provide the base host set.
  --host           One exact host; mutually exclusive with --hosts
  --hosts          Host selectors (comma/space-separated; exact names, globs,
                   -exclusions, or `all`). With --group, filters the group hosts;
                   default: config.defaultHosts or all)
  --require-hosts  Exact hosts that must remain in the fully resolved selection
  --nix-config     Build one NixOS configuration for the single positively
                   selected connection host; exclusions remain connection-only
  --sha            Commit to check out before running

Build Action Options (`run`, `deploy`, `build`):
  --strategy       auto|nix|agent; build execution strategy (also dev-build);
                   agent is experimental; requires installed caller/builder profiles
                   auto currently selects nix.
                   Explicit choice is forwarded to CI; no silent fallback.
  --build-host     local|<ssh-host> (default: first config.builders entry, else local)
  --build-host-deploy-mode auto|cache|local-copy (default: auto)
  --build-cache-url Signed cache URL for remote deploy builds
  --build-cache-host Host identity that owns --build-cache-url
  --build-plan-jobs Parallel host build-plan evals (default: auto = threads/2+1)
  --build-jobs     Parallel host builds (default: 1)
  --build-logs     Pass -L/--print-build-logs to nix build

Dev Build Action Options (`dev-build`):
  --host           One exact host to build into result-dev/<host>
  --hosts          Host selectors to build into result-dev/<host> links
                   (default: config.defaultHosts or all)
  --build-plan-jobs Parallel host build-plan evals (default: auto = threads/2+1)
  --build-jobs     Parallel host builds (default: 1)

Deploy Action Options (`run`, `deploy`):
  --goal           switch|boot|test|dry-activate (default: switch)
  --deploy-jobs    Parallel deploys within a dependency wave (default: 8)
  --deploy-jobs-per-domain
                   Parallel deploys sharing a topmost parent domain
                   (default: --deploy-jobs)
  --verify-jobs    Parallel rollback snapshot and post-deploy health-check work
                   (default: 16)
  --bootstrap      Always use bootstrap SSH user/key selection
  --no-rollback    Disable rollback if any deploy fails
  --no-verify      Skip post-deploy health checks; deploy failures can still roll back
  --prefix-host-logs Always prefix host log lines

Clean Action Options (`clean` or `--clean`):
  --clean          auto|all (default: auto)
                   auto removes /dev/shm/nixbot and /var/tmp/nixbot run/diag
                   dirs older than 1 day; all removes those roots entirely.
                   With --ci-trigger, runs the same cleanup on the CI host.

Host Workflow Ordering Options (`run`, `deploy`, `build`, `check-bootstrap`):
  --control-plane-first
                   Run the controller then registry hosts first. By default,
                   this control-plane unit runs last.

Workflow Behavior Options:
  --dry            Print commands without applying changes
  --force          Bypass change-detection gates
  --restart-managed
                   Redeploy selected hosts and restart their active or
                   auto-start managed services after activation
  --dirty          Allow running from a dirty repo root (worktree = HEAD)
  --dirty-staged   Like --dirty, but overlay staged changes into the worktree
  --skip-global-lock
                   Skip the operator-machine action mutex for manual parallel
                   nixbot runs. Deploy and rollback activation locks still
                   apply on target hosts.
  --no-override    Skip the operator override file only. Tracked route data and
                   --route still apply.
  --config-override <path>
                   Name the operator override file explicitly. Outranks
                   ABIRD_HOST_MANAGER_CONFIG_OVERRIDE, then
                   NIXBOT_CONFIG_OVERRIDE_PATH, then the sibling *.override.nix.
                   Rejected together with --no-override.
  --route auto|default|cf|ts
                   Named route for transports executed by this process
                   (default: auto). auto uses a direct local config.route when
                   allowed, otherwise default on a tracked managed executor and
                   cf on an unmanaged developer machine.
  --log-format     auto|gh|plain (default: auto)

Auth / Config Options:
  --user           Default deploy user override
  --ssh-key        SSH key path for deploy target auth (.age or private key file)
  --operator-user  Fallback/operator SSH user override
  --operator-key   Fallback/operator SSH key path override
  --bootstrap-key
                   Deploy key material to install through the operator path
  --known-hosts    known_hosts override for all hosts
  --config         Nix deploy config path (default: hosts/nixbot.nix)
                   Top-level target/port/proxyJump/proxyCommand define the
                   implicit default route. routes.cf/routes.ts accept a target
                   string or complete transport attrset.
  --age-key-file   Age/SSH identity used to decrypt `*.age` secrets
  --discover-keys  Fallback decrypt identity discovery (auto|on|off; default: auto)

Bootstrap/Forced-Command Options:
  --ci-check-ssh-key-path .age key override for bootstrap checks

Remote Trigger Options:
  --ci-trigger Run remotely on the CI host via SSH and exit. The caller's route
               reaches the controller only; it is never forwarded.
  --ci-host   CI host hostname/IP
  --ci-user   CI host user (default: nixbot)
  --ci-ssh-key Optional SSH private key content for CI trigger
  --ci-known-hosts Optional known_hosts content for CI trigger

Repo Options:
  --repo-url       Repo URL for cloning a managed repo root
  --repo-path      Persistent repo root for sync and per-run worktrees
  --use-repo-script Re-exec from the worktree copy of this script; disabled by
                    default for security

Environment (Workflow Selection):
  NIXBOT_GROUPS               Same as --group
  NIXBOT_HOSTS                Same as --hosts
  NIXBOT_NIX_CONFIG           Same as --nix-config
  NIXBOT_SHA                  Same as --sha

Environment (Build Actions):
  NIXBOT_STRATEGY             Same as --strategy; CLI overrides a valid env default
  NIXBOT_BUILD_HOST           Same as --build-host
  NIXBOT_BUILD_HOST_DEPLOY_MODE Same as --build-host-deploy-mode
  NIXBOT_BUILD_CACHE_URL      Same as --build-cache-url
  NIXBOT_BUILD_CACHE_HOST     Same as --build-cache-host
  NIXBOT_BUILD_PLAN_JOBS      Same as --build-plan-jobs (n or auto)
  NIXBOT_BUILD_PLAN_CACHE     Enable persistent build-plan cache (default: 1)
  NIXBOT_BUILD_PLAN_CACHE_DIR Persistent build-plan cache directory override
  NIXBOT_BUILD_JOBS           Same as --build-jobs
  NIXBOT_BUILD_LOGS           Same as --build-logs (bool)
  NIXBOT_BUILD_HEARTBEAT_SECS Remote build heartbeat interval; 0 disables (default: 30)
  NIXBOT_ACTIVATION_HEARTBEAT_SECS Remote deploy/rollback activation heartbeat interval; 0 disables (default: 30)

Environment (Deploy Actions):
  NIXBOT_GOAL                 Same as --goal
  NIXBOT_JOBS                 Same as --deploy-jobs
  NIXBOT_JOBS_PER_DOMAIN      Same as --deploy-jobs-per-domain
  NIXBOT_VERIFY_JOBS          Same as --verify-jobs
  NIXBOT_NO_ROLLBACK          Same as --no-rollback (bool)
  NIXBOT_NO_VERIFY            Same as --no-verify (bool)
  NIXBOT_PREFIX_HOST_LOGS     Same as --prefix-host-logs (bool)

Environment (Host Workflow Ordering):
  NIXBOT_CONTROL_PLANE_FIRST Same as --control-plane-first (bool)
  NIXBOT_LOCAL_SELF_TARGET    Self-target transport policy: auto|on|off
                              (default: auto)
  NIXBOT_ROUTE               Same as --route (auto|default|cf|ts;
                             default: auto)

Environment (Workflow Behavior):
  NIXBOT_FORCE                Same as --force (bool: 1/0, true/false, yes/no)
  NIXBOT_RESTART_MANAGED      Same as --restart-managed (bool)
  NIXBOT_SKIP_GLOBAL_LOCK     Same as --skip-global-lock (bool)
  NIXBOT_DIRTY                Same as --dirty (bool: 1/0, true/false, yes/no)
  NIXBOT_DIRTY_STAGED          Same as --dirty-staged (bool: 1/0, true/false, yes/no)
  NIXBOT_DRY                  Same as --dry (bool)
  NIXBOT_LOG_FORMAT           Same as --log-format

Environment (Auth / Config):
  GITHUB_TOKEN               GitHub API token; also projected into Nix access-tokens
  GH_TOKEN                   Fallback GitHub API token when GITHUB_TOKEN is unset
  NIXBOT_USER                 Same as --user
  NIXBOT_SSH_KEY              Same as --ssh-key
  NIXBOT_OPERATOR_USER        Same as --operator-user
  NIXBOT_OPERATOR_KEY         Same as --operator-key
  NIXBOT_BOOTSTRAP_KEY        Same as --bootstrap-key
  NIXBOT_SSH_KNOWN_HOSTS      Same as --known-hosts
  NIXBOT_SSH_CONNECT_TIMEOUT_SECS SSH TCP/banner timeout for deploy transport
                              setup (default: 30)
  NIXBOT_CONFIG               Same as --config
  AGE_KEY_FILE                Same as --age-key-file
  NIXBOT_DISCOVER_KEYS        Same as --discover-keys (auto|on|off)

Environment (Bootstrap / Forced-Command):
  NIXBOT_BOOTSTRAP            Same as --bootstrap (bool)
  NIXBOT_CI_SSH_KEY_PATH Same as --ci-check-ssh-key-path

Environment (Remote Trigger):
  NIXBOT_CI_TRIGGER      Same as --ci-trigger (bool)
  NIXBOT_CI_HOST         Same as --ci-host
  NIXBOT_CI_USER         Same as --ci-user
  NIXBOT_CI_SSH_KEY      Same as --ci-ssh-key
  NIXBOT_CI_KNOWN_HOSTS  Same as --ci-known-hosts

Environment (Repo):
  NIXBOT_REPO_URL             Same as --repo-url
  NIXBOT_REPO_PATH            Same as --repo-path
  NIXBOT_REPO_SSH_KEY_PATHS   Colon-separated SSH key paths used for Git repo clone/fetch
  NIXBOT_REPO_KNOWN_HOSTS_FILE Persistent known_hosts file for repository Git transport
  NIXBOT_USE_REPO_SCRIPT      Same as --use-repo-script (bool)

Environment (Terraform actions):
  R2_ACCOUNT_ID               Cloudflare account ID used for the shared R2 backend endpoint
  R2_STATE_BUCKET             R2 bucket name for Terraform state
  R2_ACCESS_KEY_ID            R2 access key ID
  R2_SECRET_ACCESS_KEY        R2 secret access key
  R2_STATE_KEY                Optional Cloudflare state object key override
  GCP_STATE_BUCKET            GCS bucket name for GCP Terraform state
  GCP_STATE_PREFIX            Optional GCP state object prefix override
  GCP_BACKEND_IMPERSONATE_SERVICE_ACCOUNT Optional service account email for GCS backend access
  GOOGLE_APPLICATION_CREDENTIALS Path to the Google service-account JSON used for provider auth
  NIXBOT_TF_DIR               Optional single-project override; must match the requested phase suffix
  CLOUDFLARE_API_TOKEN        Provider-specific Cloudflare API token, required by Cloudflare projects

Runtime:
  Workflow actions and `tofu` always re-exec inside `nix shell` to provide a
  consistent toolchain: age, git, jq, nix, openssh, and opentofu.
  `deps` re-execs and exits after verification.
  `check-deps` only checks the current environment.

Local tofu wrapper:
  `nixbot tofu ...` runs OpenTofu locally in the same runtime shell.
  For recognized `tf/<provider>-<phase>` projects, it can auto-load backend
  and provider secrets plus decrypted `-var-file` inputs when none are set.
  GCP projects can also auto-load `GOOGLE_APPLICATION_CREDENTIALS`,
  `GCP_STATE_BUCKET`, and `GCP_BACKEND_IMPERSONATE_SERVICE_ACCOUNT` from
  encrypted files under `data/secrets/globals/gcp/`.
  This mode is local-only and not supported via ci trigger.
USAGE
	printf '%s' "${usage_text}"
}

die() {
	echo "$*" >&2
	exit 1
}

set_user_override() {
	local value="$1" source="$2"

	if [ -n "${NIXBOT_USER_OVERRIDE}" ] && [ "${NIXBOT_USER_OVERRIDE}" != "${value}" ]; then
		die "Conflicting user overrides: ${source} differs from earlier value"
	fi
	NIXBOT_USER_OVERRIDE="${value}"
}

set_key_override() {
	local value="$1" source="$2"

	if [ -n "${NIXBOT_KEY_PATH_OVERRIDE}" ] && [ "${NIXBOT_KEY_PATH_OVERRIDE}" != "${value}" ]; then
		die "Conflicting SSH key overrides: ${source} differs from earlier value"
	fi
	NIXBOT_KEY_PATH_OVERRIDE="${value}"
}

set_operator_user_override() {
	local value="$1" source="$2"

	if [ -n "${NIXBOT_OPERATOR_USER_OVERRIDE}" ] && [ "${NIXBOT_OPERATOR_USER_OVERRIDE}" != "${value}" ]; then
		die "Conflicting operator user overrides: ${source} differs from earlier value"
	fi
	NIXBOT_OPERATOR_USER_OVERRIDE="${value}"
}

set_operator_key_override() {
	local value="$1" source="$2"

	if [ -n "${NIXBOT_OPERATOR_KEY_PATH_OVERRIDE}" ] && [ "${NIXBOT_OPERATOR_KEY_PATH_OVERRIDE}" != "${value}" ]; then
		die "Conflicting operator key overrides: ${source} differs from earlier value"
	fi
	NIXBOT_OPERATOR_KEY_PATH_OVERRIDE="${value}"
}

##### Color #####

_NIXBOT_C_RESET=$'\033[0m'
_NIXBOT_C_RED=$'\033[31m'
_NIXBOT_C_GREEN=$'\033[32m'
_NIXBOT_C_YELLOW=$'\033[38;5;178m'
_NIXBOT_C_GRAY=$'\033[90m'

_NIXBOT_HOST_PALETTE=(
	$'\033[36m'
	$'\033[34m'
	$'\033[35m'
	$'\033[33m'
	$'\033[94m'
	$'\033[95m'
	$'\033[96m'
	$'\033[92m'
	$'\033[93m'
)

should_use_color() {
	case "${NIXBOT_FORCE_COLOR:-}" in
	1 | true | yes | on)
		return 0
		;;
	esac
	case "${NO_COLOR:-}" in
	?*)
		return 1
		;;
	esac
	case "${LOG_FORMAT:-auto}" in
	gh | github-actions)
		return 1
		;;
	auto)
		[ "${GITHUB_ACTIONS:-false}" = "true" ] && return 1
		;;
	plain | "")
		;;
	*)
		return 1
		;;
	esac
	[ -t 2 ]
}

host_color_index() {
	local node="$1" hash=2166136261 ord=0 i

	for ((i = 0; i < ${#node}; i++)); do
		printf -v ord '%d' "'${node:i:1}"
		hash=$(((hash ^ ord) * 16777619 & 0xFFFFFFFF))
	done
	printf '%s\n' "$((hash % ${#_NIXBOT_HOST_PALETTE[@]}))"
}

host_color_code() {
	local node="$1" phase="${2:-${_NIXBOT_HOST_LOG_PHASE:-}}"
	local idx

	case "${phase}" in
	rollback)
		printf '%s' "${_NIXBOT_C_GRAY}"
		;;
	*)
		idx="$(host_color_index "${node}")"
		printf '%s' "${_NIXBOT_HOST_PALETTE[idx]}"
		;;
	esac
}

colorize() {
	local code="$1" text="$2"

	if should_use_color; then
		printf '%s%s%s' "${code}" "${text}" "${_NIXBOT_C_RESET}"
	else
		printf '%s' "${text}"
	fi
}

status_color_code() {
	local status="$1"

	case "${status}" in
	FAIL*)
		printf '%s' "${_NIXBOT_C_RED}"
		;;
	ok | built)
		printf '%s' "${_NIXBOT_C_GREEN}"
		;;
	*)
		printf '%s' "${_NIXBOT_C_GRAY}"
		;;
	esac
}

summary_host_line_color_code() {
	local status="$1"

	case "${status}" in
	FAIL*)
		printf '%s' "${_NIXBOT_C_RED}"
		;;
	optional*)
		printf '%s' "${_NIXBOT_C_YELLOW}"
		;;
	rolled\ back | ok\ \(skip\) | skip)
		printf '%s' "${_NIXBOT_C_GRAY}"
		;;
	esac
}

format_summary_host_line() {
	local node="$1" status="$2" timing_suffix="$3"
	local line="" line_color="" status_text=""

	line="  - ${node}: ${status}${timing_suffix}"
	line_color="$(summary_host_line_color_code "${status}")"
	if [ -n "${line_color}" ]; then
		colorize "${line_color}" "${line}"
		return
	fi
	if [ "${status}" = "ok" ]; then
		status_text="$(colorize "${_NIXBOT_C_GREEN}" "${status}")"
		printf '  - %s: %s%s' "${node}" "${status_text}" "${timing_suffix}"
		return
	fi
	printf '%s' "${line}"
}

##### Init Vars #####

absolute_invocation_path() {
	local path="$1" base="${NIXBOT_INVOCATION_CWD:-}"

	[ -n "${base}" ] || base="$(pwd -P)"
	case "${path}" in
	/*) printf '%s\n' "${path}" ;;
	*) printf '%s/%s\n' "${base%/}" "${path}" ;;
	esac
}

override_config_path_for() {
	local config_path="$1" repo_root="" resolved_config="" override_config=""

	case "${config_path}" in
	*.nix) ;;
	*) return 0 ;;
	esac

	if [[ "${config_path}" == /* ]]; then
		resolved_config="${config_path}"
	else
		if repo_root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
			resolved_config="${repo_root}/${config_path}"
		fi
		if [ -z "${resolved_config}" ] || [ ! -f "${resolved_config}" ]; then
			resolved_config="$(pwd -P)/${config_path}"
		fi
	fi

	override_config="${resolved_config%.nix}.override.nix"
	if [ -f "${override_config}" ]; then
		printf '%s\n' "${override_config}"
		return 0
	fi

	return 0
}

resolve_ssh_tty_stdin_path() {
	if [ -t 0 ] || [ -t 1 ] || [ -t 2 ]; then
		printf '/dev/tty\n'
	else
		printf '/dev/null\n'
	fi
}

capture_initial_tty_state() {
	local tty_path="" tty_state=""

	tty_path="$(resolve_ssh_tty_stdin_path)"
	[ "${tty_path}" = "/dev/tty" ] || return 0
	if tty_state="$(stty -g <"${tty_path}" 2>/dev/null)"; then
		NIXBOT_TTY_STDIN_PATH="${tty_path}"
		NIXBOT_TTY_STTY_STATE="${tty_state}"
	fi
}

restore_initial_tty_state() {
	[ -n "${NIXBOT_TTY_STDIN_PATH}" ] || return 0
	[ -n "${NIXBOT_TTY_STTY_STATE}" ] || return 0

	stty "${NIXBOT_TTY_STTY_STATE}" <"${NIXBOT_TTY_STDIN_PATH}" 2>/dev/null || true
}

configure_github_nix_access_token() {
	local github_token="${GITHUB_TOKEN:-${GH_TOKEN:-}}" token_setting=""

	[[ -n "$github_token" ]] || return 0
	if [[ "$github_token" == *[$' \t\r\n']* ]]; then
		die "GITHUB_TOKEN and GH_TOKEN must not contain whitespace"
	fi

	# Nixbot may re-exec through nix shell. Export the normalized token and
	# append the Nix setting once so both the bootstrap and re-executed process
	# authenticate without replacing any caller-provided Nix configuration.
	export GITHUB_TOKEN="$github_token"
	token_setting="extra-access-tokens = github.com=${github_token}"
	case $'\n'"${NIX_CONFIG:-}"$'\n' in
	*$'\n'"${token_setting}"$'\n'*) ;;
	*)
		if [[ -n "${NIX_CONFIG:-}" ]]; then
			export NIX_CONFIG="${NIX_CONFIG}"$'\n'"${token_setting}"
		else
			export NIX_CONFIG="$token_setting"
		fi
		;;
	esac
}

##### Build execution strategy #####

# Thin selector only; the agent lifecycle remains in the host-agent Rust crate.
parse_build_strategy() {
	case "$1" in
	auto | nix | agent) printf '%s\n' "$1" ;;
	legacy) printf 'nix\n' ;;
	owned) printf 'agent\n' ;;
	*) die "Unsupported build strategy: $1 (expected auto|nix|agent)" ;;
	esac
}

resolve_build_strategy() {
	case "$1" in
	auto | nix | legacy) printf 'nix\n' ;;
	# Experimental; runs only in abird-host-manager (see delegate_agent_strategy).
	agent | owned) printf 'agent\n' ;;
	*) parse_build_strategy "$1" >/dev/null ;;
	esac
}

# Rust owns the agent backend end to end; Bash never runs a second lifecycle.
delegate_agent_strategy() {
	exec abird-host-manager fleet "${ACTION}" "$@"
}

action_uses_build_strategy() {
	case "$1" in
	run | deploy | build | dev-build) return 0 ;;
	*) return 1 ;;
	esac
}

require_build_strategy() {
	BUILD_STRATEGY_EFFECTIVE="$(resolve_build_strategy "${BUILD_STRATEGY_REQUEST:-auto}")" || return "$?"
}

append_build_strategy_args() {
	local -n strategy_args_ref="$1"

	# Omit implicit auto for old controllers; freeze explicit CLI/env intent.
	if [ "${BUILD_STRATEGY_EXPLICIT:-0}" -eq 1 ] || [ "${BUILD_STRATEGY_REQUEST:-auto}" != auto ]; then
		# Keep existing CI/re-exec peers compatible; public names are normalized.
		case "${BUILD_STRATEGY_REQUEST}" in
		nix) strategy_args_ref+=(--strategy legacy) ;;
		agent) strategy_args_ref+=(--strategy owned) ;;
		*) strategy_args_ref+=(--strategy "${BUILD_STRATEGY_REQUEST}") ;;
		esac
	fi
}

init_vars() {
	if [ -z "${NIXBOT_EXECUTOR_KIND:-}" ]; then
		if [ -n "${SSH_ORIGINAL_COMMAND:-}" ] ||
			[ "${ABIRD_HOST_MANAGER_CONTROLLER_EXECUTION:-}" = 1 ]; then
			NIXBOT_EXECUTOR_KIND="managed"
		else
			NIXBOT_EXECUTOR_KIND="developer"
		fi
	fi
	case "${NIXBOT_EXECUTOR_KIND}" in
	managed | developer) ;;
	*) die "Unsupported NIXBOT_EXECUTOR_KIND: ${NIXBOT_EXECUTOR_KIND}" ;;
	esac
	export NIXBOT_EXECUTOR_KIND

	# Repository-sensitive commands must resolve the checkout selected by Nixbot,
	# not an inherited Git plumbing context. Keep this list aligned with the
	# native manager's GIT_REPOSITORY_ENVIRONMENT.
	unset \
		GIT_ALTERNATE_OBJECT_DIRECTORIES \
		GIT_COMMON_DIR \
		GIT_DIR \
		GIT_GRAFT_FILE \
		GIT_IMPLICIT_WORK_TREE \
		GIT_INDEX_FILE \
		GIT_NAMESPACE \
		GIT_OBJECT_DIRECTORY \
		GIT_PREFIX \
		GIT_SHALLOW_FILE \
		GIT_WORK_TREE

	HOST=""
	HOST_FROM_FLAG=0
	HOSTS_FROM_FLAG=0
	HOSTS_RAW="${NIXBOT_HOSTS:-all}"
	HOSTS_EXPLICIT=0
	REQUIRED_HOSTS_RAW=""
	[ -z "${NIXBOT_HOSTS+x}" ] || HOSTS_EXPLICIT=1
	NIXBOT_NIX_CONFIG="${NIXBOT_NIX_CONFIG:-}"
	NIXBOT_NIX_CONFIG_HOST=""
	GROUPS_RAW="${NIXBOT_GROUPS:-}"
	GROUP_FROM_FLAG=0
	ACTION=""
	HOST_ACTION=""
	GOAL="${NIXBOT_GOAL:-switch}"
	BUILD_STRATEGY_REQUEST="$(parse_build_strategy "${NIXBOT_STRATEGY:-auto}")" || return "$?"
	BUILD_STRATEGY_EXPLICIT=0
	[ -z "${NIXBOT_STRATEGY:-}" ] || BUILD_STRATEGY_EXPLICIT=1
	BUILD_STRATEGY_EFFECTIVE=""
	BUILD_HOST="${NIXBOT_BUILD_HOST:-local}"
	BUILD_HOST_EXPLICIT=0
	[ -z "${NIXBOT_BUILD_HOST+x}" ] || BUILD_HOST_EXPLICIT=1
	BUILD_HOST_DEPLOY_MODE="${NIXBOT_BUILD_HOST_DEPLOY_MODE:-auto}"
	BUILD_CACHE_URL="${NIXBOT_BUILD_CACHE_URL:-}"
	BUILD_CACHE_HOST="${NIXBOT_BUILD_CACHE_HOST:-}"
	BUILD_HOST_LEASE_PID=""
	BUILD_HOST_LEASE_STATE_FILE=""
	BUILD_PLAN_JOBS="${NIXBOT_BUILD_PLAN_JOBS:-auto}"
	BUILD_PLAN_CACHE_ENABLED="${NIXBOT_BUILD_PLAN_CACHE:-1}"
	NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY=""
	NIXBOT_BUILD_PLAN_ATTR_BASE=""
	NIXBOT_BUILD_PLAN_ATTR_SUFFIX=""
	NIXBOT_BUILD_PLAN_NIX_ARGS=()
	BUILD_JOBS="${NIXBOT_BUILD_JOBS:-1}"
	BUILD_LOGS=0
	NIXBOT_BUILD_HEARTBEAT_SECS="${NIXBOT_BUILD_HEARTBEAT_SECS:-30}"
	BUILD_HOST_LEASE_HEARTBEAT_SECS=15
	NIXBOT_ACTIVATION_HEARTBEAT_SECS="${NIXBOT_ACTIVATION_HEARTBEAT_SECS:-30}"
	NIXBOT_BUILD_NIX_ARGS=()
	NIXBOT_BUILD_PLAN_DIR=""
	NIXBOT_PARALLEL_JOBS="${NIXBOT_JOBS:-8}"
	NIXBOT_PARALLEL_JOBS_PER_DOMAIN="${NIXBOT_JOBS_PER_DOMAIN:-${NIXBOT_JOBS:-8}}"
	NIXBOT_JOBS_PER_DOMAIN_EXPLICIT=0
	if [ -n "${NIXBOT_JOBS_PER_DOMAIN:-}" ]; then
		NIXBOT_JOBS_PER_DOMAIN_EXPLICIT=1
	fi
	NIXBOT_VERIFY_JOBS="${NIXBOT_VERIFY_JOBS:-16}"
	NIXBOT_IF_CHANGED=1
	TF_IF_CHANGED=1
	FORCE_REQUESTED=0
	RESTART_MANAGED=0
	SKIP_HOST_LOCAL_ACTION_LOCK=0
	ALLOW_DIRTY_REPO=0
	OVERLAY_STAGED=0
	DIRTY_STAGED_PATCH_STDIN=0
	DIRTY_STAGED_PATCH_FILE=""
	DIRTY_STAGED_BASE_SHA=""
	FORCE_BOOTSTRAP_PATH=0
	SKIP_CONFIG_OVERRIDE=0
	CONTROL_PLANE_FIRST=0
	NIXBOT_CONTROLLER_HOST_ROLE=""
	NIXBOT_REGISTRY_HOST_ROLES_JSON='[]'
	NIXBOT_CONTROL_PLANE_HOSTS_JSON='[]'
	DRY_RUN=0
	ROLLBACK_ON_FAILURE=1
	VERIFY_AFTER_DEPLOY=1
	FORCE_PREFIX_HOST_LOGS=0
	PREFIX_HOST_LOGS_EXPLICIT=0
	LOG_FORMAT="${NIXBOT_LOG_FORMAT:-auto}"
	NIXBOT_LOCAL_SELF_TARGET_MODE="${NIXBOT_LOCAL_SELF_TARGET:-auto}"
	NIXBOT_ROUTE_REQUEST="${NIXBOT_ROUTE:-auto}"
	NIXBOT_ROUTE_EXPLICIT=0
	[ -z "${NIXBOT_ROUTE+x}" ] || NIXBOT_ROUTE_EXPLICIT=1
	NIXBOT_ROUTE_SOURCE_HINT="env"
	NIXBOT_PARENT_SETTLE_TIMEOUT="${NIXBOT_PARENT_SETTLE_TIMEOUT:-180}"
	NIXBOT_PARENT_SNAPSHOT_READY_TIMEOUT="${NIXBOT_PARENT_SNAPSHOT_READY_TIMEOUT:-45}"
	NIXBOT_PARENT_SNAPSHOT_READY_INTERVAL_SECS="${NIXBOT_PARENT_SNAPSHOT_READY_INTERVAL_SECS:-5}"
	NIXBOT_PARENT_READINESS_SLOW_SECS="${NIXBOT_PARENT_READINESS_SLOW_SECS:-10}"
	NIXBOT_PARENT_READINESS_LAST_ELAPSED_SECS=0
	NIXBOT_CLEAN_MODE="${NIXBOT_CLEAN:-}"
	NIXBOT_CONTROL_PERSIST_SECS="${NIXBOT_CONTROL_PERSIST_SECS:-120}"
	NIXBOT_SSH_CONNECT_TIMEOUT_SECS="${NIXBOT_SSH_CONNECT_TIMEOUT_SECS:-30}"
	NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS="${NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS:-5}"
	NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX="${NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX:-3}"
	NIXBOT_REMOTE_READ_TIMEOUT_SECS="${NIXBOT_REMOTE_READ_TIMEOUT_SECS:-20}"
	NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS="${NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS:-1200}"
	NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS="${NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS:-180}"
	NIXBOT_CANCEL_REQUESTED=0
	NIXBOT_CANCEL_LAST_SIGNAL_EPOCH=0
	NIXBOT_CANCEL_ACTIVE_DEPLOYS_SEEN=0
	NIXBOT_CANCEL_REMOTE_WAIT_DONE=0
	NIXBOT_CANCEL_EXIT_STATUS=130
	NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS=0
	NIXBOT_SCRIPT_PATH="${BASH_SOURCE[0]:-$0}"
	if command -v readlink >/dev/null 2>&1; then
		NIXBOT_SCRIPT_PATH="$(readlink -f "${NIXBOT_SCRIPT_PATH}" 2>/dev/null || printf '%s\n' "${NIXBOT_SCRIPT_PATH}")"
	fi
	NIXBOT_PROCESS_GROUP="$(ps -o pgid= -p "$$" 2>/dev/null | tr -d '[:space:]' || true)"
	NIXBOT_PARENT_PROCESS_GROUP="$(ps -o pgid= -p "${PPID}" 2>/dev/null | tr -d '[:space:]' || true)"
	NIXBOT_DEPLOY_STARTED=0
	NIXBOT_FORCE_CANCEL_SIGNAL_COUNT="${NIXBOT_FORCE_CANCEL_SIGNAL_COUNT:-3}"
	NIXBOT_FORCE_CANCEL_WINDOW_SECS="${NIXBOT_FORCE_CANCEL_WINDOW_SECS:-3}"
	NIXBOT_CANCEL_TERM_GRACE_SECS="${NIXBOT_CANCEL_TERM_GRACE_SECS:-2}"
	NIXBOT_REMOTE_CANCEL_GRACE_SECS="${NIXBOT_REMOTE_CANCEL_GRACE_SECS:-10}"
	NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE="${NIXBOT_PARENT_RECONCILE_TEMPLATE:-}"
	NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE="${NIXBOT_PARENT_SETTLE_TEMPLATE:-}"
	if [ -z "${NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE}" ]; then
		NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE="${NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE_FALLBACK}"
	fi
	if [ -z "${NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE}" ]; then
		NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE="${NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE_FALLBACK}"
	fi
	NIXBOT_INVOCATION_CWD="$(pwd -P)"
	NIXBOT_CONFIG_PATH="${NIXBOT_CONFIG:-${NIXBOT_DEFAULT_CONFIG_PATH}}"
	local override_abird="${ABIRD_HOST_MANAGER_CONFIG_OVERRIDE:-}"
	local override_nixbot="${NIXBOT_CONFIG_OVERRIDE_PATH:-}"
	NIXBOT_CONFIG_OVERRIDE_PATH=""
	CONFIG_OVERRIDE_EXPLICIT=0
	CONFIG_OVERRIDE_FLAG=0
	CONFIG_OVERRIDE_ENV_NAME=""
	CONFIG_OVERRIDE_PINNED=0
	CONFIG_OVERRIDE_PINNED_PATH=""
	local override_env_name="" override_env_value=""
	for override_env_name in ABIRD_HOST_MANAGER_CONFIG_OVERRIDE NIXBOT_CONFIG_OVERRIDE_PATH; do
		case "${override_env_name}" in
		ABIRD_HOST_MANAGER_CONFIG_OVERRIDE) override_env_value="${override_abird}" ;;
		NIXBOT_CONFIG_OVERRIDE_PATH) override_env_value="${override_nixbot}" ;;
		esac
		[ -n "${override_env_value}" ] || continue
		CONFIG_OVERRIDE_ENV_NAME="${override_env_name}"
		CONFIG_OVERRIDE_EXPLICIT=1
		NIXBOT_CONFIG_OVERRIDE_PATH="$(absolute_invocation_path "${override_env_value}")"
		break
	done
	if [ -n "${CONFIG_OVERRIDE_ENV_NAME}" ]; then
		export "${CONFIG_OVERRIDE_ENV_NAME}=${NIXBOT_CONFIG_OVERRIDE_PATH}"
	fi
	NIXBOT_ROUTE_ACTIVE=""
	NIXBOT_ROUTE_SOURCE=""
	NIXBOT_ROUTE_SELF=""
	SHA="${NIXBOT_SHA:-}"
	CI_TRIGGER=0
	CI_TRIGGER_HOST="${NIXBOT_CI_HOST:-}"
	CI_TRIGGER_HOST_EXPLICIT=0
	[ -z "${NIXBOT_CI_HOST+x}" ] || CI_TRIGGER_HOST_EXPLICIT=1
	CI_TRIGGER_INVENTORY_HOST=""
	CI_TRIGGER_PORT="22"
	CI_TRIGGER_PROXY_COMMAND=""
	CI_TRIGGER_PROXY_CHAIN=""
	CI_TRIGGER_USER="${NIXBOT_CI_USER:-nixbot}"
	CI_TRIGGER_SSH_KEY="${NIXBOT_CI_SSH_KEY:-}"
	CI_TRIGGER_KNOWN_HOSTS="${NIXBOT_CI_KNOWN_HOSTS:-}"
	CI_TRIGGER_SSH_OPTS=()
	AGE_DECRYPT_IDENTITY_FILE="${AGE_KEY_FILE:-${HOME}/.ssh/id_ed25519}"
	AGE_DECRYPT_IDENTITY_FILE_EXPLICIT=0
	[ -n "${AGE_KEY_FILE:-}" ] && AGE_DECRYPT_IDENTITY_FILE_EXPLICIT=1
	DISCOVER_DECRYPT_KEYS_MODE="${NIXBOT_DISCOVER_KEYS:-auto}"
	REEXEC_FROM_REPO=0
	REPO_PATH_EXPLICIT=0
	[ -n "${NIXBOT_REPO_PATH:-}" ] && REPO_PATH_EXPLICIT=1
	NIXBOT_REPO_ROOT_LOCK_TIMEOUT="${NIXBOT_REPO_ROOT_LOCK_TIMEOUT:-60}"
	NIXBOT_STATE_LOCK_TIMEOUT="${NIXBOT_STATE_LOCK_TIMEOUT:-30}"
	NIXBOT_TRANSPORT_RETRY_ATTEMPTS="${NIXBOT_TRANSPORT_RETRY_ATTEMPTS:-3}"
	NIXBOT_TRANSPORT_RETRY_DELAY_SECS="${NIXBOT_TRANSPORT_RETRY_DELAY_SECS:-2}"
	TF_WORK_DIR="${NIXBOT_TF_DIR:-}"
	TF_CHANGE_BASE_REF=""
	_NIXBOT_LOG_GROUP_DEPTH=0
	_NIXBOT_LOG_GROUP_SCOPE=""
	_NIXBOT_HOST_LOG_PREFIX_ACTIVE=0
	_NIXBOT_HOST_LOG_PHASE=""
	NIXBOT_RUN_STARTED_EPOCH="$(date +%s)"
	NIXBOT_RUN_STARTED_AT="$(format_epoch "${NIXBOT_RUN_STARTED_EPOCH}")"

	clear_run_summary_state

	NIXBOT_USER_OVERRIDE="${NIXBOT_USER:-}"
	NIXBOT_KEY_PATH_OVERRIDE="${NIXBOT_SSH_KEY:-}"
	NIXBOT_OPERATOR_USER_OVERRIDE="${NIXBOT_OPERATOR_USER:-}"
	NIXBOT_OPERATOR_KEY_PATH_OVERRIDE="${NIXBOT_OPERATOR_KEY:-}"
	NIXBOT_BOOTSTRAP_KEY_OVERRIDE="${NIXBOT_BOOTSTRAP_KEY:-}"
	NIXBOT_KNOWN_HOSTS_OVERRIDE="${NIXBOT_SSH_KNOWN_HOSTS:-}"
	NIXBOT_CI_KEY_PATH_OVERRIDE="${NIXBOT_CI_SSH_KEY_PATH:-}"

	set_discover_keys_mode "${DISCOVER_DECRYPT_KEYS_MODE}"

	if parse_bool_env "${NIXBOT_FORCE:-0}"; then
		enable_force_mode
	fi
	if parse_bool_env "${NIXBOT_RESTART_MANAGED:-0}"; then
		enable_restart_managed_mode
	fi
	if parse_bool_env "${NIXBOT_SKIP_GLOBAL_LOCK:-0}"; then
		SKIP_HOST_LOCAL_ACTION_LOCK=1
	fi
	if parse_bool_env "${NIXBOT_DIRTY:-0}"; then
		ALLOW_DIRTY_REPO=1
	fi
	if parse_bool_env "${NIXBOT_DIRTY_STAGED:-0}"; then
		OVERLAY_STAGED=1
		ALLOW_DIRTY_REPO=1
	fi
	if parse_bool_env "${NIXBOT_CONTROL_PLANE_FIRST:-0}"; then
		CONTROL_PLANE_FIRST=1
	fi
	if parse_bool_env "${NIXBOT_BOOTSTRAP:-0}"; then
		FORCE_BOOTSTRAP_PATH=1
	fi
	if parse_bool_env "${NIXBOT_BUILD_LOGS:-0}"; then
		BUILD_LOGS=1
	fi
	if parse_bool_env "${NIXBOT_DRY:-0}"; then
		enable_dry_run_mode
	fi
	if parse_bool_env "${NIXBOT_NO_ROLLBACK:-0}"; then
		ROLLBACK_ON_FAILURE=0
	fi
	if parse_bool_env "${NIXBOT_NO_VERIFY:-0}"; then
		VERIFY_AFTER_DEPLOY=0
	fi
	if [ -n "${NIXBOT_PREFIX_HOST_LOGS:-}" ]; then
		if parse_bool_env "${NIXBOT_PREFIX_HOST_LOGS}"; then
			set_prefix_host_logs_mode 1
		else
			set_prefix_host_logs_mode 0
		fi
	fi
	if parse_bool_env "${NIXBOT_CI_TRIGGER:-0}"; then
		CI_TRIGGER=1
	fi
	if parse_bool_env "${NIXBOT_USE_REPO_SCRIPT:-0}"; then
		REEXEC_FROM_REPO=1
	fi

	NIXBOT_DEFAULT_USER="root"
	NIXBOT_DEFAULT_PORT="22"
	NIXBOT_DEFAULT_KEY_PATH=""
	NIXBOT_DEFAULT_KNOWN_HOSTS=""
	NIXBOT_DEFAULT_BOOTSTRAP_KEY=""
	NIXBOT_DEFAULT_BOOTSTRAP_USER="root"
	NIXBOT_DEFAULT_BOOTSTRAP_PORT="${NIXBOT_DEFAULT_PORT}"
	NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH=""
	NIXBOT_DEFAULT_AGE_IDENTITY_KEY=""
	NIXBOT_HOSTS_JSON='{}'
	NIXBOT_GROUPS_JSON='{}'
	NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON='{}'

	NIXBOT_TMP_DIR=""
	NIXBOT_DIAG_DIR="${NIXBOT_RUNTIME_DIAG_DIR:-}"
	NIXBOT_KEEP_DIAG_DIR=0
	NIXBOT_KEEP_DIAG_ON_FAILURE=0
	NIXBOT_DIAG_REPORTED=0
	NIXBOT_TTY_LOCK_DIR=""
	NIXBOT_TTY_STDIN_PATH=""
	NIXBOT_TTY_STTY_STATE=""
	NIXBOT_CONFIG_DIR=""
	# These process-local caches are read and written through line_state_* namerefs.
	# shellcheck disable=SC2034
	BOOTSTRAP_READY_NODES=""
	# shellcheck disable=SC2034
	PRIMARY_READY_NODES=""
	PREP_DEPLOY_NODE=""
	PREP_DEPLOY_SSH_TARGET=""
	PREP_DEPLOY_NIX_SSHOPTS=""
	PREP_USING_BOOTSTRAP_FALLBACK=0
	PREP_DEPLOY_AGE_IDENTITY_KEY=""
	PREP_DEPLOY_AGE_IDENTITY_FILE=""
	PREP_DEPLOY_AGE_IDENTITY_SHA=""
	PREP_DEPLOY_LOCAL_EXEC=0
	PREP_DEPLOY_SELF_TARGET=0
	PREP_DEPLOY_SSH_OPTS=()
	PRIMARY_PROBE_LAST_OUTPUT=""
	REMOTE_STORE_FAILURE_TRANSPORT_LOSS=0
	CURRENT_HOST_IDENTITY_ALIASES=()
	CURRENT_HOST_ALIASES=()
	CURRENT_HOST_ADDRESSES=()
	# shellcheck disable=SC2034
	SELF_TARGET_NOTICE_KEYS=""
	ROLLBACK_OK_HOSTS=()
	ROLLBACK_FAILED_HOSTS=()
	DEPLOY_FAILED_ROLLBACK_OK_HOSTS=()
	DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS=()
	HEALTH_FAILED_HOSTS=()
	HEALTH_FAILED_ROLLBACK_OK_HOSTS=()
	HEALTH_FAILED_ROLLBACK_FAILED_HOSTS=()
	FULLY_SKIPPED_HOSTS=()
	OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS=()
	OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS=()
	OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS=()
	NIXBOT_HOST_LOCAL_LOCK_PATH="${NIXBOT_HOST_LOCAL_LOCK_PATH:-/dev/shm/nixbot-host-local.lock.d}"
	NIXBOT_HOST_LOCAL_LOCK_FD=""

	CI_TRIGGER_KEY_PATH="data/secrets/globals/ci/nixbot-ci-ssh.key.age"
	REMOTE_NIXBOT_BASE="/var/lib/nixbot"
	REMOTE_NIXBOT_SSH_DIR="${REMOTE_NIXBOT_BASE}/.ssh"
	REMOTE_NIXBOT_AGE_DIR="${REMOTE_NIXBOT_BASE}/.age"
	REMOTE_NIXBOT_DEPLOY_SCRIPT="/run/current-system/sw/bin/nixbot"
	REMOTE_NIXBOT_PRIMARY_KEY="${REMOTE_NIXBOT_SSH_DIR}/id_ed25519"
	REMOTE_NIXBOT_LEGACY_KEY="${REMOTE_NIXBOT_SSH_DIR}/id_ed25519_legacy"
	REMOTE_NIXBOT_AUTHORIZED_KEYS="/etc/ssh/authorized_keys.d/nixbot"
	REMOTE_NIXBOT_AGE_IDENTITY="${REMOTE_NIXBOT_AGE_DIR}/identity"
	REMOTE_CURRENT_SYSTEM_PATH="/run/current-system"
	REMOTE_HOST_AGENT_CONFIG_DIR="/etc/abird-host-agent"
	REMOTE_HOST_AGENT_STATE_DIR="/var/lib/abird-host-agent"
	REMOTE_HOST_AGENT_RUNTIME_DIR="/run/abird-host-agent"
	REMOTE_SYSTEM_PROFILE_PATH="/nix/var/nix/profiles/system"
	REMOTE_WRAPPER_BIN_DIR="/run/wrappers/bin"
	REMOTE_SYSTEM_BIN_DIR="/run/current-system/sw/bin"
	REMOTE_SYSTEM_FLOCK="${REMOTE_SYSTEM_BIN_DIR}/flock"
	REMOTE_NIX_STORE_LOCK_TARGET="/nix/var/nix"
	REMOTE_RUNTIME_PATH="${REMOTE_WRAPPER_BIN_DIR}:${REMOTE_SYSTEM_BIN_DIR}"
	REMOTE_SYSTEM_BASH="${REMOTE_SYSTEM_BIN_DIR}/bash"
	SSH_NULL_KNOWN_HOSTS_FILE="/dev/null"
	SSH_NULL_CONFIG_FILE="/dev/null"
	RUNTIME_WORK_ROOT="/dev/shm/nixbot"
	RUNTIME_WORK_FALLBACK_ROOT="${TMPDIR:-/tmp}/nixbot"
	NIXBOT_DIAG_KEEP_ROOT="/var/tmp/nixbot"
	CI_KNOWN_HOSTS_PREFIX="ci-known-hosts"
	NODE_KNOWN_HOSTS_PREFIX="known_hosts"
	REPO_KNOWN_HOSTS_PREFIX="repo-known-hosts"
	TMP_SECRETS_DIR=""
	TMP_SSH_DIR=""
	TMP_TARGET_DIR=""
	TMP_STDERR_DIR=""
	TMP_STDOUT_DIR=""
	TMP_BUILD_RESULTS_DIR=""
	TMP_BUILD_PLAN_DIR=""
	TMP_TF_ARTIFACT_DIR=""
	TMP_ACTIVE_DEPLOY_DIR=""
	TMP_DEPLOY_JOB_DIR=""
	TMP_STATE_LOCK_DIR=""
	REPO_DEPLOY_SCRIPT_REL="pkgs/tools/nixbot/nixbot.sh"
	REMOTE_BOOTSTRAP_KEY_TMP_PREFIX="bootstrap-key."
	REMOTE_AGE_IDENTITY_TMP_PREFIX="age-identity."
	TF_CLOUDFLARE_API_TOKEN_PATH="data/secrets/globals/cloudflare/api-token.key.age"
	TF_R2_ACCOUNT_ID_PATH="data/secrets/globals/cloudflare/r2-account-id.key.age"
	TF_R2_STATE_BUCKET_PATH="data/secrets/globals/cloudflare/r2-state-bucket.key.age"
	TF_R2_ACCESS_KEY_ID_PATH="data/secrets/globals/cloudflare/r2-access-key-id.key.age"
	TF_R2_SECRET_ACCESS_KEY_PATH="data/secrets/globals/cloudflare/r2-secret-access-key.key.age"
	TF_GCP_APPLICATION_CREDENTIALS_PATH="data/secrets/globals/gcp/application-default-credentials.json.age"
	TF_GCP_STATE_BUCKET_PATH="data/secrets/globals/gcp/state-bucket.key.age"
	TF_GCP_BACKEND_IMPERSONATE_SERVICE_ACCOUNT_PATH="data/secrets/globals/gcp/backend-impersonate-service-account.key.age"
	TF_SECRETS_DIR="data/secrets/globals/tf"
	TF_PROJECT_NAMES=(
		cloudflare-dns
		cloudflare-platform
		# gcp-platform
		cloudflare-apps
	)

	# `REPO_ROOT` is the long-lived source mirror. Runs never execute from it
	# directly; they materialize `REPO_WORKTREE_ROOT` and switch into that tree.
	REPO_BASE="${REMOTE_NIXBOT_BASE}"
	REPO_ROOT="$(absolute_invocation_path "${NIXBOT_REPO_ROOT:-${NIXBOT_REPO_PATH:-${REPO_BASE}/nix}}")"
	REPO_WORKTREE_ROOT="${NIXBOT_REPO_WORKTREE_ROOT:-}"
	if [ -n "${REPO_WORKTREE_ROOT}" ]; then
		REPO_WORKTREE_ROOT="$(absolute_invocation_path "${REPO_WORKTREE_ROOT}")"
	fi
	REPO_ROOT_LOCK_DIR=""
	REPO_ROOT_MANAGED=1
	REPO_URL="${NIXBOT_REPO_URL:-}"
	REPO_SSH_KEY_PATHS="${NIXBOT_REPO_SSH_KEY_PATHS:-${REMOTE_NIXBOT_PRIMARY_KEY}}"
	RUNTIME_WORK_DIR="${NIXBOT_RUNTIME_WORK_DIR:-}"

	init_current_host_aliases
	normalize_host_action
}

##### Core Helpers #####

init_current_host_aliases() {
	local alias="" addr=""

	CURRENT_HOST_IDENTITY_ALIASES=()
	CURRENT_HOST_ALIASES=()
	CURRENT_HOST_ADDRESSES=()
	while IFS= read -r alias; do
		[ -n "${alias}" ] || continue
		append_unique_array_item CURRENT_HOST_IDENTITY_ALIASES "${alias}"
	done < <(hostname 2>/dev/null | awk 'NF' || true)
	while IFS= read -r alias; do
		[ -n "${alias}" ] || continue
		append_unique_array_item CURRENT_HOST_ALIASES "${alias}"
		append_unique_array_item CURRENT_HOST_ALIASES "${alias%%.*}"
	done < <(
		{
			hostname -s 2>/dev/null || true
			hostname 2>/dev/null || true
			hostname -f 2>/dev/null || true
		} | awk 'NF'
	)

	for alias in "${CURRENT_HOST_ALIASES[@]}"; do
		[ -n "${alias}" ] || continue
		while IFS= read -r addr; do
			[ -n "${addr}" ] || continue
			append_unique_array_item CURRENT_HOST_ADDRESSES "${addr}"
		done < <(resolve_identifier_addresses "${alias}")
	done

	if command -v ip >/dev/null 2>&1; then
		while IFS= read -r addr; do
			[ -n "${addr}" ] || continue
			append_unique_array_item CURRENT_HOST_ADDRESSES "${addr}"
		done < <(ip -o addr show up 2>/dev/null | awk '{split($4, a, "/"); print a[1]}' | awk 'NF')
	fi
}

set_env_from_file_if_unset() {
	local var_name="$1" file_path="$2" value=""

	if [ -n "${!var_name:-}" ] || [ ! -f "${file_path}" ]; then
		return
	fi

	value="$(<"${file_path}")"
	if [ -z "${value}" ]; then
		return
	fi

	printf -v "${var_name}" '%s' "${value}"
	export "${var_name?}"
}

set_env_path_from_file_if_unset() {
	local var_name="$1" file_path="$2"

	if [ -n "${!var_name:-}" ] || [ ! -f "${file_path}" ]; then
		return
	fi

	printf -v "${var_name}" '%s' "${file_path}"
	export "${var_name?}"
}

load_env_value_from_secret_file_if_unset() {
	local var_name="$1" secret_path="$2" decrypted_file=""

	[ -z "${!var_name:-}" ] || return 0
	ensure_tmp_dir
	decrypted_file="$(resolve_runtime_key_file "${secret_path}" 1)"
	set_env_from_file_if_unset "${var_name}" "${decrypted_file}"
}

load_env_path_from_secret_file_if_unset() {
	local var_name="$1" secret_path="$2" decrypted_file=""

	[ -z "${!var_name:-}" ] || return 0
	ensure_tmp_dir
	decrypted_file="$(resolve_runtime_key_file "${secret_path}" 1)"
	set_env_path_from_file_if_unset "${var_name}" "${decrypted_file}"
}

require_nonempty_env_var() {
	local var_name="$1"
	[ -n "${!var_name:-}" ] || die "Missing required environment variable: ${var_name}"
}

require_existing_file_env_var() {
	local var_name="$1"

	require_nonempty_env_var "${var_name}"
	[ -f "${!var_name}" ] || die "Environment variable ${var_name} must point to an existing file: ${!var_name}"
}

parse_bool_env() {
	local raw="${1:-}"
	case "${raw}" in
	1 | true | TRUE | yes | YES | on | ON) return 0 ;;
	"" | 0 | false | FALSE | no | NO | off | OFF) return 1 ;;
	*) die "Unsupported boolean value: ${raw}" ;;
	esac
}

is_signal_exit_status() {
	case "${1:-}" in
	130 | 143)
		return 0
		;;
	*)
		return 1
		;;
	esac
}

# Sets OPTVAL and OPTSHIFT for --flag/--flag=value argument pairs.
take_optval() {
	case "$1" in
	*=*)
		OPTVAL="${1#*=}"
		OPTSHIFT=1
		;;
	*)
		[ "$#" -ge 2 ] || die "Missing value for $1"
		case "$2" in
		--*) die "Missing value for $1 before $2" ;;
		esac
		OPTVAL="$2"
		OPTSHIFT=2
		;;
	esac
}

enable_force_mode() {
	NIXBOT_IF_CHANGED=0
	TF_IF_CHANGED=0
	FORCE_REQUESTED=1
}

enable_restart_managed_mode() {
	NIXBOT_IF_CHANGED=0
	RESTART_MANAGED=1
}

enable_dry_run_mode() {
	DRY_RUN=1
	NIXBOT_IF_CHANGED=0
}

set_prefix_host_logs_mode() {
	local enabled="$1"
	PREFIX_HOST_LOGS_EXPLICIT=1
	FORCE_PREFIX_HOST_LOGS="${enabled}"
}

set_log_format_mode() {
	case "$1" in
	github-actions)
		LOG_FORMAT="gh"
		;;
	*)
		LOG_FORMAT="$1"
		;;
	esac
}

default_auto_build_plan_jobs() {
	local threads=""

	threads="$(nproc 2>/dev/null || printf '1\n')"
	[[ "${threads}" =~ ^[1-9][0-9]*$ ]] || threads=1
	printf '%s\n' "$(((threads / 2) + 1))"
}

is_github_actions_log_mode() {
	case "${LOG_FORMAT}" in
	gh | github-actions)
		return 0
		;;
	auto)
		[ "${GITHUB_ACTIONS:-false}" = "true" ]
		return
		;;
	plain)
		return 1
		;;
	*)
		die "Unsupported --log-format: ${LOG_FORMAT}"
		;;
	esac
}

set_discover_keys_mode() {
	case "$1" in
	auto | on | off)
		DISCOVER_DECRYPT_KEYS_MODE="$1"
		;;
	*)
		die "Unsupported --discover-keys: $1"
		;;
	esac
}

should_discover_decrypt_keys() {
	case "${DISCOVER_DECRYPT_KEYS_MODE}" in
	on)
		return 0
		;;
	off)
		return 1
		;;
	auto)
		[ "${AGE_DECRYPT_IDENTITY_FILE_EXPLICIT}" -eq 0 ]
		return
		;;
	*)
		die "Unsupported discover-keys mode: ${DISCOVER_DECRYPT_KEYS_MODE}"
		;;
	esac
}

emit_age_decrypt_identity_candidates() {
	{
		printf '%s\n' "${AGE_DECRYPT_IDENTITY_FILE}"
		if should_discover_decrypt_keys; then
			printf '%s\n' "${REMOTE_NIXBOT_PRIMARY_KEY}"
			printf '%s\n' "${REMOTE_NIXBOT_AGE_IDENTITY}"
		fi
	} | awk 'NF && !seen[$0]++'
}

announce_age_decrypt_identity_candidates() {
	local candidate="" rendered="" first=1

	while IFS= read -r candidate; do
		[ -n "${candidate}" ] || continue
		[ -f "${candidate}" ] || continue
		if [ "${first}" -eq 1 ]; then
			rendered="${candidate}"
			first=0
		else
			rendered="${rendered}, ${candidate}"
		fi
	done < <(emit_age_decrypt_identity_candidates)

	if [ "${first}" -eq 1 ]; then
		echo "(none found)"
	else
		echo "${rendered}"
	fi
}

normalize_host_action() {
	HOST_ACTION="$(resolved_host_action "${ACTION}")"
}

action_is_tf_project_only() {
	case "${1:-}" in
	tf/*) return 0 ;;
	*) return 1 ;;
	esac
}

tf_action_project_name() {
	local action="${1:-}"

	case "${action}" in
	tf/*)
		printf '%s\n' "${action#tf/}"
		;;
	*)
		return 1
		;;
	esac
}

tf_project_phase_from_name() {
	local project_name="$1"
	local phase="${project_name##*-}"

	case "${phase}" in
	dns | platform | apps)
		printf '%s\n' "${phase}"
		;;
	*)
		return 1
		;;
	esac
}

tf_project_name_is_configured() {
	local project_name="$1" configured_project_name=""

	for configured_project_name in "${TF_PROJECT_NAMES[@]}"; do
		[ "${configured_project_name}" = "${project_name}" ] && return 0
	done

	return 1
}

action_is_supported() {
	case "${1:-}" in
	run | build | dev-build | deploy | tf | tf-dns | tf-platform | tf-apps | check-bootstrap | clean | list-hosts | list-groups) return 0 ;;
	*)
		if action_is_tf_project_only "${1:-}"; then
			tf_project_name_is_configured "$(tf_action_project_name "${1:-}")"
			return
		fi
		return 1
		;;
	esac
}

action_is_tf_only() {
	case "${1:-}" in
	tf | tf-dns | tf-platform | tf-apps) return 0 ;;
	*)
		action_is_tf_project_only "${1:-}"
		;;
	esac
}

resolved_host_action() {
	case "${1:-}" in
	run) printf 'deploy\n' ;;
	dev-build) printf 'build\n' ;;
	clean) printf 'clean\n' ;;
	*) printf '%s\n' "${1:-}" ;;
	esac
}

emit_normalized_hosts() {
	local raw="$1" token=""
	local -a seen_tokens=()

	# Also used before runtime bootstrap: split commas/spaces/newlines, preserve
	# token bytes and first-seen order. Like awk NF, ignore tab-only records.
	while IFS= read -r token; do
		[ -n "${token//$'\t'/}" ] || continue
		array_contains "${token}" "${seen_tokens[@]}" && continue
		seen_tokens+=("${token}")
		printf '%s\n' "${token}"
	done <<<"${raw//[ ,]/$'\n'}"
}

host_token_is_glob() {
	local token="$1"

	case "${token}" in
	*'*'* | *'?'* | *'['*) return 0 ;;
	*) return 1 ;;
	esac
}

valid_host_name() {
	local name="$1"

	[[ "${name}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]]
}

normalize_hosts_input() {
	local raw="$1" token="" normalized="" separator=""

	while IFS= read -r token; do
		normalized+="${separator}${token}"
		separator=,
	done < <(emit_normalized_hosts "${raw}")
	printf '%s\n' "${normalized}"
}

nix_config_host_from_selectors() {
	local raw="$1" token="" selected=""

	while IFS= read -r token; do
		[ -n "${token}" ] || continue
		case "${token}" in
		-*) continue ;;
		all) return 1 ;;
		esac
		host_token_is_glob "${token}" && return 1
		valid_host_name "${token}" || return 1
		[ -z "${selected}" ] || return 1
		selected="${token}"
	done < <(emit_normalized_hosts "${raw}")

	[ -n "${selected}" ] || return 1
	printf '%s\n' "${selected}"
}

host_nix_config_for() {
	local node="$1"

	if [ -n "${NIXBOT_NIX_CONFIG}" ] && [ "${node}" = "${NIXBOT_NIX_CONFIG_HOST}" ]; then
		printf '%s\n' "${NIXBOT_NIX_CONFIG}"
	else
		printf '%s\n' "${node}"
	fi
}

normalize_groups_input() {
	normalize_hosts_input "$1"
}

append_group_raw() {
	local value="$1"

	[ -n "${value}" ] || return 0
	if [ -n "${GROUPS_RAW}" ]; then
		GROUPS_RAW="${GROUPS_RAW},${value}"
	else
		GROUPS_RAW="${value}"
	fi
}

bash_args_to_json_array() {
	if [ "$#" -eq 0 ]; then
		printf '[]\n'
		return
	fi

	printf '%s\n' "$@" | jq -Rcn '[inputs]'
}

json_array_to_bash_array() {
	local json="$1"
	# shellcheck disable=SC2034
	local -n jatba_array_out_ref="$2"

	# shellcheck disable=SC2034
	mapfile -t jatba_array_out_ref < <(jq -r '.[]' <<<"${json}")
}

# Flat JSON scalars → Bash map; preserve whitespace, reject unrepresentable NULs.
# shellcheck disable=SC2034
json_object_to_bash_map() {
	local jotbm_json="$1" jotbm_fd="" jotbm_pid="" jotbm_key="" jotbm_value=""
	# shellcheck disable=SC2178
	local -n jotbm_map_out_ref="$2"

	jotbm_map_out_ref=()
	exec {jotbm_fd}< <(jq -sj '
    if length != 1 or (.[0] | type) != "object" then
      error("expected one JSON object of scalar fields")
    else .[0] end
    | to_entries as $entries
    | if any($entries[];
        .key == "" or (.key | contains("\u0000"))
        or (.value | type == "array" or type == "object")
        or (.value | tostring | contains("\u0000")))
      then error("Bash fields require non-empty keys, scalar values, and no NULs")
      else $entries[]
        | .key, "\u0000", (if .value == null then "" else (.value | tostring) end), "\u0000"
      end
  ' <<<"${jotbm_json}")
	jotbm_pid=$!
	while IFS= read -r -d '' jotbm_key && IFS= read -r -d '' jotbm_value; do
		jotbm_map_out_ref["${jotbm_key}"]="${jotbm_value}"
	done <&"${jotbm_fd}"
	exec {jotbm_fd}<&-
	# Process substitution otherwise hides decoder failures.
	if ! wait "${jotbm_pid}"; then
		jotbm_map_out_ref=()
		return 1
	fi
}

json_array_to_bash_set() {
	local json="$1"
	# shellcheck disable=SC2178
	local -n jatbs_set_out_ref="$2"
	local item=""

	# shellcheck disable=SC2034
	while IFS= read -r item; do
		[ -n "${item}" ] || continue
		jatbs_set_out_ref["${item}"]=1
	done < <(jq -r '.[]' <<<"${json}")
}

encode_ssh_command_args() {
	printf '%s\0' "$@" | base64 | tr -d '\n'
}

shell_quote_argv() {
	local arg="" sep=""

	for arg in "$@"; do
		printf '%s%q' "${sep}" "${arg}"
		sep=" "
	done
	printf '\n'
}

emit_remote_function_command() {
	local invoke_cmd="$1" remote_fn=""
	shift

	for remote_fn in "$@"; do
		case "${remote_fn}" in
		_remote_*) ;;
		*) die "Remote command helper must use _remote_ prefix: ${remote_fn}" ;;
		esac
		declare -f "${remote_fn}" || die "Missing remote command helper: ${remote_fn}"
	done
	printf '%s\n' "${invoke_cmd}"
}

decode_ssh_command_args() {
	local encoded_args="$1"

	printf '%s' "${encoded_args}" | base64 -d
}

##### Argument Parsing #####

parse_args() {
	local normalized_required_hosts=""

	while [ "$#" -gt 0 ]; do
		case "$1" in
		--list-hosts)
			ACTION="list-hosts"
			HOST_ACTION="list-hosts"
			shift
			;;
		--list-groups)
			ACTION="list-groups"
			shift
			;;
		--sha | --sha=*)
			take_optval "$@"
			SHA="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--host | --host=*)
			take_optval "$@"
			HOST="${OPTVAL}"
			HOST_FROM_FLAG=1
			shift "${OPTSHIFT}"
			;;
		--hosts | --hosts=*)
			take_optval "$@"
			HOSTS_RAW="${OPTVAL}"
			HOSTS_FROM_FLAG=1
			HOSTS_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--require-hosts | --require-hosts=*)
			take_optval "$@"
			normalized_required_hosts="$(normalize_hosts_input "${OPTVAL}")"
			[ -n "${normalized_required_hosts}" ] || die "--require-hosts cannot be empty"
			REQUIRED_HOSTS_RAW="$(normalize_hosts_input "${REQUIRED_HOSTS_RAW},${normalized_required_hosts}")"
			shift "${OPTSHIFT}"
			;;
		--nix-config | --nix-config=*)
			take_optval "$@"
			NIXBOT_NIX_CONFIG="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--group | --group=*)
			take_optval "$@"
			GROUP_FROM_FLAG=1
			append_group_raw "${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--goal | --goal=*)
			take_optval "$@"
			GOAL="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--strategy | --strategy=*)
			take_optval "$@"
			BUILD_STRATEGY_REQUEST="$(parse_build_strategy "${OPTVAL}")" || return "$?"
			BUILD_STRATEGY_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--build-host | --build-host=*)
			take_optval "$@"
			BUILD_HOST="${OPTVAL}"
			BUILD_HOST_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--build-cache-url | --build-cache-url=*)
			take_optval "$@"
			BUILD_CACHE_URL="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--build-cache-host | --build-cache-host=*)
			take_optval "$@"
			BUILD_CACHE_HOST="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--build-host-deploy-mode | --build-host-deploy-mode=*)
			take_optval "$@"
			BUILD_HOST_DEPLOY_MODE="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--build-plan-jobs | --build-plan-jobs=*)
			take_optval "$@"
			BUILD_PLAN_JOBS="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--build-jobs | --build-jobs=*)
			take_optval "$@"
			BUILD_JOBS="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--build-logs)
			BUILD_LOGS=1
			shift
			;;
		--no-build-logs)
			BUILD_LOGS=0
			shift
			;;
		--deploy-jobs | --deploy-jobs=*)
			take_optval "$@"
			NIXBOT_PARALLEL_JOBS="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--deploy-jobs-per-domain | --deploy-jobs-per-domain=*)
			take_optval "$@"
			NIXBOT_PARALLEL_JOBS_PER_DOMAIN="${OPTVAL}"
			NIXBOT_JOBS_PER_DOMAIN_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--verify-jobs | --verify-jobs=*)
			take_optval "$@"
			NIXBOT_VERIFY_JOBS="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--clean)
			ACTION="clean"
			if [ "$#" -gt 1 ] && [[ "${2:-}" != --* ]]; then
				NIXBOT_CLEAN_MODE="$2"
				shift 2
			else
				NIXBOT_CLEAN_MODE="auto"
				shift
			fi
			;;
		--clean=*)
			take_optval "$@"
			ACTION="clean"
			NIXBOT_CLEAN_MODE="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--force)
			enable_force_mode
			shift
			;;
		--restart-managed)
			enable_restart_managed_mode
			shift
			;;
		--skip-global-lock)
			SKIP_HOST_LOCAL_ACTION_LOCK=1
			shift
			;;
		--dirty)
			ALLOW_DIRTY_REPO=1
			shift
			;;
		--dirty-staged)
			OVERLAY_STAGED=1
			ALLOW_DIRTY_REPO=1
			shift
			;;
		--dirty-staged-patch-stdin)
			DIRTY_STAGED_PATCH_STDIN=1
			OVERLAY_STAGED=1
			ALLOW_DIRTY_REPO=1
			shift
			;;
		--dirty-staged-base | --dirty-staged-base=*)
			take_optval "$@"
			DIRTY_STAGED_BASE_SHA="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--no-override)
			# File-scoped only: skip the operator *.override.nix overlay. Tracked
			# route data and --route still apply.
			[ "${CONFIG_OVERRIDE_FLAG}" -eq 0 ] ||
				die "--no-override cannot be combined with --config-override"
			SKIP_CONFIG_OVERRIDE=1
			NIXBOT_CONFIG_OVERRIDE_PATH=""
			shift
			;;
		--config-override | --config-override=*)
			take_optval "$@"
			[ -n "${OPTVAL}" ] || die "--config-override requires a non-empty path"
			[ "${SKIP_CONFIG_OVERRIDE}" -eq 0 ] ||
				die "--no-override cannot be combined with --config-override"
			CONFIG_OVERRIDE_FLAG=1
			CONFIG_OVERRIDE_EXPLICIT=1
			NIXBOT_CONFIG_OVERRIDE_PATH="$(absolute_invocation_path "${OPTVAL}")"
			shift "${OPTSHIFT}"
			;;
		--route | --route=*)
			take_optval "$@"
			case "${OPTVAL}" in
			auto | default | cf | ts) NIXBOT_ROUTE_REQUEST="${OPTVAL}" ;;
			*) die "Unsupported --route value: ${OPTVAL} (expected auto|default|cf|ts)" ;;
			esac
			NIXBOT_ROUTE_EXPLICIT=1
			NIXBOT_ROUTE_SOURCE_HINT="cli"
			shift "${OPTSHIFT}"
			;;
		--bootstrap)
			FORCE_BOOTSTRAP_PATH=1
			shift
			;;
		--control-plane-first)
			CONTROL_PLANE_FIRST=1
			shift
			;;
		--dry)
			enable_dry_run_mode
			shift
			;;
		--no-rollback)
			ROLLBACK_ON_FAILURE=0
			shift
			;;
		--no-verify)
			VERIFY_AFTER_DEPLOY=0
			shift
			;;
		--prefix-host-logs)
			set_prefix_host_logs_mode 1
			shift
			;;
		--log-format | --log-format=*)
			take_optval "$@"
			set_log_format_mode "${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--operator-user | --operator-user=*)
			take_optval "$@"
			set_operator_user_override "${OPTVAL}" "--operator-user"
			shift "${OPTSHIFT}"
			;;
		--operator-key | --operator-key=*)
			take_optval "$@"
			set_operator_key_override "${OPTVAL}" "--operator-key"
			shift "${OPTSHIFT}"
			;;
		--bootstrap-key | --bootstrap-key=*)
			take_optval "$@"
			NIXBOT_BOOTSTRAP_KEY_OVERRIDE="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--user | --user=*)
			take_optval "$@"
			set_user_override "${OPTVAL}" "--user"
			shift "${OPTSHIFT}"
			;;
		--ssh-key | --ssh-key=*)
			take_optval "$@"
			set_key_override "${OPTVAL}" "--ssh-key"
			shift "${OPTSHIFT}"
			;;
		--known-hosts | --known-hosts=*)
			take_optval "$@"
			NIXBOT_KNOWN_HOSTS_OVERRIDE="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--config | --config=*)
			take_optval "$@"
			NIXBOT_CONFIG_PATH="${OPTVAL}"
			if [ "${SKIP_CONFIG_OVERRIDE}" -eq 1 ]; then
				NIXBOT_CONFIG_OVERRIDE_PATH=""
			fi
			shift "${OPTSHIFT}"
			;;
		--age-key-file | --age-key-file=*)
			take_optval "$@"
			AGE_DECRYPT_IDENTITY_FILE="${OPTVAL}"
			AGE_DECRYPT_IDENTITY_FILE_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--discover-keys)
			set_discover_keys_mode on
			shift
			;;
		--no-discover-keys)
			set_discover_keys_mode off
			shift
			;;
		--discover-keys=*)
			take_optval "$@"
			set_discover_keys_mode "${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--repo-url | --repo-url=*)
			take_optval "$@"
			REPO_URL="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--repo-path | --repo-path=*)
			take_optval "$@"
			REPO_ROOT="$(absolute_invocation_path "${OPTVAL}")"
			REPO_PATH_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--use-repo-script)
			REEXEC_FROM_REPO=1
			shift
			;;
		--ci-check-ssh-key-path | --ci-check-ssh-key-path=*)
			take_optval "$@"
			NIXBOT_CI_KEY_PATH_OVERRIDE="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--ci-trigger)
			CI_TRIGGER=1
			shift
			;;
		--ci-host | --ci-host=*)
			take_optval "$@"
			CI_TRIGGER_HOST="${OPTVAL}"
			CI_TRIGGER_HOST_EXPLICIT=1
			shift "${OPTSHIFT}"
			;;
		--ci-user | --ci-user=*)
			take_optval "$@"
			CI_TRIGGER_USER="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--ci-ssh-key | --ci-ssh-key=*)
			take_optval "$@"
			CI_TRIGGER_SSH_KEY="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		--ci-known-hosts | --ci-known-hosts=*)
			take_optval "$@"
			CI_TRIGGER_KNOWN_HOSTS="${OPTVAL}"
			shift "${OPTSHIFT}"
			;;
		-h | --help)
			usage
			exit 0
			;;
		*)
			usage
			die "Unknown argument: $1"
			;;
		esac
	done

	if [ "${HOST_FROM_FLAG}" -eq 1 ]; then
		[ "${HOSTS_FROM_FLAG}" -eq 0 ] || die "Use either --host or --hosts, not both"
		[ -n "${HOST}" ] || die "--host cannot be empty"
		[ "${HOST}" != "all" ] || die "--host requires one exact host; use --hosts=all for fleet selection"
		valid_host_name "${HOST}" ||
			die "--host must start and end with a letter or number, and use only letters, numbers, and hyphens"
		HOSTS_RAW="${HOST}"
		HOSTS_EXPLICIT=1
	fi
	[ -n "${HOSTS_RAW}" ] || die "--hosts cannot be empty"
	if [ -n "${NIXBOT_NIX_CONFIG}" ]; then
		valid_host_name "${NIXBOT_NIX_CONFIG}" ||
			die "--nix-config must be a valid NixOS configuration name"
		NIXBOT_NIX_CONFIG_HOST="$(nix_config_host_from_selectors "${HOSTS_RAW}")" ||
			die "--nix-config requires exactly one positive, exact host selector"
	fi
	if [ "${GROUP_FROM_FLAG}" -eq 1 ] && [ -z "$(normalize_groups_input "${GROUPS_RAW}")" ]; then
		die "--group cannot be empty"
	fi

	action_is_supported "${ACTION}" || die "Unsupported action: ${ACTION}"
	normalize_host_action
	if [ "${RESTART_MANAGED}" -eq 1 ] && [ "${HOST_ACTION}" != deploy ]; then
		die "--restart-managed requires the run or deploy action"
	fi
	if [ "${RESTART_MANAGED}" -eq 1 ] && [ "${GOAL}" != switch ] && [ "${GOAL}" != test ]; then
		die "--restart-managed requires --goal switch or --goal test"
	fi
	if [ "${ACTION}" = "clean" ] && [ -z "${NIXBOT_CLEAN_MODE}" ]; then
		NIXBOT_CLEAN_MODE="auto"
	fi
	case "${NIXBOT_CLEAN_MODE}" in
	"" | auto | all) ;;
	*) die "Unsupported --clean: ${NIXBOT_CLEAN_MODE}" ;;
	esac
	case "${GOAL}" in
	switch | boot | test | dry-activate) ;;
	*) die "Unsupported --goal: ${GOAL}" ;;
	esac

	case "${BUILD_HOST}" in
	local) ;;
	"") die "Unsupported --build-host: empty value" ;;
	*) ;;
	esac
	case "${BUILD_HOST_DEPLOY_MODE}" in
	auto | cache | local-copy) ;;
	*) die "Unsupported --build-host-deploy-mode: ${BUILD_HOST_DEPLOY_MODE}" ;;
	esac

	[[ "${BUILD_JOBS}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported --build-jobs: ${BUILD_JOBS} (must be a positive integer)"
	if [ "${BUILD_PLAN_JOBS}" = "auto" ]; then
		BUILD_PLAN_JOBS="$(default_auto_build_plan_jobs)"
	fi
	[[ "${BUILD_PLAN_JOBS}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported --build-plan-jobs: ${BUILD_PLAN_JOBS} (must be a positive integer or auto)"
	case "${BUILD_PLAN_CACHE_ENABLED}" in
	1 | true | TRUE | yes | YES | on | ON | "" | 0 | false | FALSE | no | NO | off | OFF) ;;
	*) die "Unsupported NIXBOT_BUILD_PLAN_CACHE: ${BUILD_PLAN_CACHE_ENABLED}" ;;
	esac
	[[ "${NIXBOT_BUILD_HEARTBEAT_SECS}" =~ ^[0-9]+$ ]] || die "Unsupported NIXBOT_BUILD_HEARTBEAT_SECS: ${NIXBOT_BUILD_HEARTBEAT_SECS} (must be a non-negative integer)"
	[[ "${NIXBOT_ACTIVATION_HEARTBEAT_SECS}" =~ ^[0-9]+$ ]] || die "Unsupported NIXBOT_ACTIVATION_HEARTBEAT_SECS: ${NIXBOT_ACTIVATION_HEARTBEAT_SECS} (must be a non-negative integer)"
	[[ "${NIXBOT_PARALLEL_JOBS}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported --deploy-jobs: ${NIXBOT_PARALLEL_JOBS} (must be a positive integer)"
	if [ "${NIXBOT_JOBS_PER_DOMAIN_EXPLICIT}" -eq 0 ]; then
		NIXBOT_PARALLEL_JOBS_PER_DOMAIN="${NIXBOT_PARALLEL_JOBS}"
	fi
	[[ "${NIXBOT_PARALLEL_JOBS_PER_DOMAIN}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported --deploy-jobs-per-domain: ${NIXBOT_PARALLEL_JOBS_PER_DOMAIN} (must be a positive integer)"
	[[ "${NIXBOT_VERIFY_JOBS}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported --verify-jobs: ${NIXBOT_VERIFY_JOBS} (must be a positive integer)"
	[[ "${NIXBOT_PARENT_READINESS_SLOW_SECS}" =~ ^[0-9]+$ ]] || die "Unsupported NIXBOT_PARENT_READINESS_SLOW_SECS: ${NIXBOT_PARENT_READINESS_SLOW_SECS} (must be a non-negative integer)"
	[[ "${NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS: ${NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS} (must be a positive integer)"
	[[ "${NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS}" =~ ^[1-9][0-9]*$ ]] || die "Unsupported NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS: ${NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS} (must be a positive integer)"
	case "${LOG_FORMAT}" in
	auto | gh | github-actions | plain) ;;
	*) die "Unsupported --log-format: ${LOG_FORMAT}" ;;
	esac
	case "${NIXBOT_ROUTE_REQUEST}" in
	auto | default | cf | ts) ;;
	*) die "Unsupported NIXBOT_ROUTE value: ${NIXBOT_ROUTE_REQUEST} (expected auto|default|cf|ts)" ;;
	esac
	if [ "${PREFIX_HOST_LOGS_EXPLICIT}" -eq 0 ] && { [ "${BUILD_PLAN_JOBS}" -gt 1 ] || [ "${BUILD_JOBS}" -gt 1 ] || [ "${NIXBOT_PARALLEL_JOBS}" -gt 1 ] || [ "${NIXBOT_VERIFY_JOBS}" -gt 1 ]; }; then
		FORCE_PREFIX_HOST_LOGS=1
	fi
	if [ -n "${SHA}" ] && ! [[ "${SHA}" =~ ^[0-9a-f]{7,40}$ ]]; then
		die "Unsupported --sha: ${SHA}"
	fi
	if [ -n "${DIRTY_STAGED_BASE_SHA}" ] && ! [[ "${DIRTY_STAGED_BASE_SHA}" =~ ^[0-9a-f]{7,40}$ ]]; then
		die "Unsupported --dirty-staged base: ${DIRTY_STAGED_BASE_SHA}"
	fi

	if [ "${CI_TRIGGER}" -eq 1 ]; then
		[ -n "${CI_TRIGGER_USER}" ] || die "--ci-user value is required"
		[ "${CONFIG_OVERRIDE_EXPLICIT}" -eq 0 ] ||
			die "--ci-trigger does not accept an explicit config override; CI uses tracked inventory only"
		SKIP_CONFIG_OVERRIDE=1
		NIXBOT_CONFIG_OVERRIDE_PATH=""
		CONFIG_OVERRIDE_PINNED=1
		CONFIG_OVERRIDE_PINNED_PATH=""
	fi
	if [ "${ACTION}" = "dev-build" ] && [ -n "${SHA}" ]; then
		die "dev-build uses the current local checkout; --sha is unsupported"
	fi
}

release_recorded_acquired_candidates() {
	local candidate_dir="${RUNTIME_WORK_DIR:-}/acquired-candidates"
	local candidate_file="" node=""
	local -a nodes=()

	[ -n "${RUNTIME_WORK_DIR:-}" ] && [ -d "${candidate_dir}" ] || return 0
	for candidate_file in "${candidate_dir}"/*.path; do
		[ -e "${candidate_file}" ] || continue
		node="${candidate_file##*/}"
		nodes+=("${node%.path}")
	done
	[ "${#nodes[@]}" -gt 0 ] || return 0
	release_acquired_candidates "${candidate_dir}" "${nodes[@]}"
}

cleanup_core() {
	local cleanup_rc="$1"

	terminate_background_jobs || true
	release_recorded_acquired_candidates || true
	release_host_local_lock || true
	restore_initial_tty_state || true
	log_group_end_all || true
	cleanup_repo_worktree || true
	if [ -n "${REPO_ROOT_LOCK_DIR}" ]; then
		release_repo_root_lock || true
	fi
	if [ "${cleanup_rc}" -ne 0 ] && [ "${NIXBOT_KEEP_DIAG_ON_FAILURE:-0}" -eq 1 ]; then
		NIXBOT_KEEP_DIAG_DIR=1
	fi
	if [ "${NIXBOT_KEEP_DIAG_DIR:-0}" -eq 1 ]; then
		keep_diag_dir || true
	else
		[ -n "${NIXBOT_DIAG_DIR:-}" ] && rm -rf "${NIXBOT_DIAG_DIR}"
	fi
	if [ -n "${RUNTIME_WORK_DIR}" ] && [ -d "${RUNTIME_WORK_DIR}" ]; then
		rm -rf "${RUNTIME_WORK_DIR}"
	fi
	rmdir "${RUNTIME_WORK_ROOT}" "${RUNTIME_WORK_FALLBACK_ROOT}" "${NIXBOT_DIAG_KEEP_ROOT}" 2>/dev/null || true
	restore_initial_tty_state || true
}

cleanup() {
	local cleanup_rc="$?" shell_opts="$-"

	case "${shell_opts}" in
	*e*)
		set +e
		;;
	esac
	cleanup_core "${cleanup_rc}"
	case "${shell_opts}" in
	*e*)
		set -e
		;;
	esac
}

cleanup_trap() {
	local cleanup_rc="$?"

	set +e
	trap - HUP INT TERM EXIT
	cleanup_core "${cleanup_rc}"
}

request_hangup() {
	echo "nixbot: received SIGHUP; cleaning up local run" >&2
	NIXBOT_KEEP_DIAG_DIR=1
	terminate_background_jobs
	exit 129
}

request_cancel() {
	local exit_status="$1" signal_name="$2"
	local now_epoch=0 last_signal_epoch=0 remaining_signals=0

	NIXBOT_CANCEL_EXIT_STATUS="${exit_status}"
	NIXBOT_KEEP_DIAG_DIR=1
	now_epoch="$(date +%s)"
	last_signal_epoch="${NIXBOT_CANCEL_LAST_SIGNAL_EPOCH:-0}"
	if [ "${last_signal_epoch}" -gt 0 ] &&
		[ $((now_epoch - last_signal_epoch)) -le "${NIXBOT_FORCE_CANCEL_WINDOW_SECS}" ]; then
		NIXBOT_CANCEL_REQUESTED=$((NIXBOT_CANCEL_REQUESTED + 1))
	else
		NIXBOT_CANCEL_REQUESTED=1
	fi
	NIXBOT_CANCEL_LAST_SIGNAL_EPOCH="${now_epoch}"

	if [ "${NIXBOT_CANCEL_REQUESTED}" -eq 1 ]; then
		if active_deploy_jobs_running; then
			NIXBOT_CANCEL_ACTIVE_DEPLOYS_SEEN=1
			echo "nixbot: received ${signal_name}; waiting for active deploy jobs to finish" >&2
			return 0
		fi
		if deploy_jobs_started; then
			echo "nixbot: received ${signal_name}; no active remote deploy remains, canceling local jobs" >&2
		else
			echo "nixbot: received ${signal_name}; no deploy job has started, canceling local jobs" >&2
		fi
		terminate_background_jobs
		exit "${exit_status}"
	fi

	if ! force_cancel_requested; then
		remaining_signals=$((NIXBOT_FORCE_CANCEL_SIGNAL_COUNT - NIXBOT_CANCEL_REQUESTED))
		echo "nixbot: received ${signal_name} again; press Ctrl-C ${remaining_signals} more time(s) within ${NIXBOT_FORCE_CANCEL_WINDOW_SECS}s to force remote cancellation" >&2
		return 0
	fi

	echo "nixbot: received ${signal_name} ${NIXBOT_CANCEL_REQUESTED} times within ${NIXBOT_FORCE_CANCEL_WINDOW_SECS}s; best-effort canceling activation and forcing local jobs down" >&2
	cancel_active_deploy_activation_units
	terminate_background_jobs force
	exit "${exit_status}"
}

cancel_requested() {
	[ "${NIXBOT_CANCEL_REQUESTED:-0}" -gt 0 ]
}

force_cancel_requested() {
	[ "${NIXBOT_CANCEL_REQUESTED:-0}" -ge "${NIXBOT_FORCE_CANCEL_SIGNAL_COUNT:-3}" ]
}

active_deploy_registry_file() {
	local node="$1" node_hash=""

	ensure_tmp_dir
	node_hash="$(printf '%s' "${node}" | sha256sum | cut -d ' ' -f 1)"
	printf '%s/%s.deploy\n' "${TMP_ACTIVE_DEPLOY_DIR}" "${node_hash}"
}

deploy_job_registry_file() {
	local pid="$1"

	ensure_tmp_dir
	printf '%s/%s.job\n' "${TMP_DEPLOY_JOB_DIR}" "${pid}"
}

deploy_activation_marker_file() {
	local node="$1" node_hash=""

	ensure_tmp_dir
	node_hash="$(printf '%s' "${node}" | sha256sum | cut -d ' ' -f 1)"
	printf '%s/%s.activation\n' "${TMP_DEPLOY_JOB_DIR}" "${node_hash}"
}

deploy_pre_switch_rejection_marker_file() {
	local node="$1" node_hash=""

	ensure_tmp_dir
	node_hash="$(printf '%s' "${node}" | sha256sum | cut -d ' ' -f 1)"
	printf '%s/%s.pre-switch-rejected\n' "${TMP_DEPLOY_JOB_DIR}" "${node_hash}"
}

nixbot_run_id() {
	local run_id=""

	ensure_runtime_work_dir
	run_id="$(basename "${RUNTIME_WORK_DIR}")"
	run_id="${run_id#run-}"
	printf '%s\n' "$(printf '%s' "${run_id}" | tr -c 'a-zA-Z0-9._-' '-')"
}

nixbot_host_unit_name() {
	local purpose="$1" node="$2" run_id="" node_hash=""

	run_id="$(nixbot_run_id)"
	node_hash="$(printf '%s' "${node}" | sha256sum | cut -c 1-16)"
	printf 'nixbot-%s-%s-%s\n' "${purpose}" "${run_id}" "${node_hash}"
}

deploy_activation_unit_name() {
	local node="$1"

	nixbot_host_unit_name switch-to-configuration "${node}"
}

deploy_activation_attempt_unit_name() {
	local node="$1" attempt="${2:-1}" unit_name=""

	unit_name="$(deploy_activation_unit_name "${node}")"
	if [ "${attempt}" -le 1 ]; then
		printf '%s\n' "${unit_name}"
	else
		printf '%s-retry%s\n' "${unit_name}" "${attempt}"
	fi
}

rollback_activation_unit_name() {
	local node="$1"

	nixbot_host_unit_name rollback-to-configuration "${node}"
}

nixbot_generation_admission_command() {
	local system_path="$1" goal="$2" admission_mode="${3:-normal}" acquisition_gate="${4:-0}"

	case "${admission_mode}" in
	normal | rollback) ;;
	*)
		echo "unsupported activation admission mode: ${admission_mode}" >&2
		return 2
		;;
	esac
	case "${acquisition_gate}" in
	0 | 1) ;;
	*)
		echo "unsupported acquisition admission gate: ${acquisition_gate}" >&2
		return 2
		;;
	esac

	printf 'set -Eeuo pipefail\n'
	printf 'system_path=%q\n' "${system_path}"
	printf 'goal=%q\n' "${goal}"
	printf 'admission_mode=%q\n' "${admission_mode}"
	printf 'acquisition_gate=%q\n' "${acquisition_gate}"
	printf 'current_system=%q\n' "${REMOTE_CURRENT_SYSTEM_PATH}"
	printf 'current_generation_preflight=%q\n' "${REMOTE_CURRENT_SYSTEM_PATH}/sw/bin/abird-host-agent-generation-preflight"
	printf 'current_placement_preflight=%q\n' "${REMOTE_CURRENT_SYSTEM_PATH}/sw/bin/abird-host-agent-service-placement-preflight"
	printf 'current_projection_preflight=%q\n' "${REMOTE_CURRENT_SYSTEM_PATH}/sw/bin/abird-host-agent-projection-preflight"
	printf 'host_agent_config_dir=%q\n' "${REMOTE_HOST_AGENT_CONFIG_DIR}"
	printf 'host_agent_state_dir=%q\n' "${REMOTE_HOST_AGENT_STATE_DIR}"
	printf 'host_agent_runtime_dir=%q\n' "${REMOTE_HOST_AGENT_RUNTIME_DIR}"
	cat <<'EOF_GENERATION_ADMISSION'
if [ ! -x "${system_path}/bin/switch-to-configuration" ]; then
	echo "system path is not activatable: ${system_path}" >&2
	exit 1
fi

reject_generation_admission() {
	printf '[generation-admission] %s\n' "$1" >&2
	echo '[generation-admission] rejected-before-switch' >&2
	exit "${2:-1}"
}

admission_programs=()
uses_current_dispatcher=0
if [ -f "${current_generation_preflight}" ] && [ -x "${current_generation_preflight}" ]; then
	admission_programs=("${current_generation_preflight}")
	uses_current_dispatcher=1
else
	# A broken registered interface must never downgrade to legacy admission.
	# Incoming-only registration is permitted on a first normal deployment;
	# its pre-switch checks own admission until that generation is current.
	admission_generations=("${current_system}")
	if [ "${admission_mode}" = rollback ]; then
		admission_generations+=("${system_path}")
	fi
	for generation in "${admission_generations[@]}"; do
		for evidence in \
			"${generation}/sw/bin/abird-host-agent-generation-preflight" \
			"${generation}/etc/abird-host-agent/generation-admission-registry.json"; do
			if [ -e "${evidence}" ] || [ -L "${evidence}" ]; then
				reject_generation_admission "generation interface exists at ${evidence} but current dispatcher is unavailable"
			fi
		done
	done

	if [ "${admission_mode}" = rollback ]; then
		if [ ! -d "${current_system}" ]; then
			reject_generation_admission "current generation is unavailable; refusing automatic rollback"
		fi
		if [ -f "${current_projection_preflight}" ] && [ -x "${current_projection_preflight}" ]; then
			# Compatibility with generations deployed before the dispatcher.
			# Only the current generation may supply rollback admission.
			if [ -f "${current_placement_preflight}" ] && [ -x "${current_placement_preflight}" ]; then
				admission_programs+=("${current_placement_preflight}")
			else
				for evidence in \
					"${current_placement_preflight}" \
					"${system_path}/sw/bin/abird-host-agent-service-placement-preflight" \
					"${current_system}/etc/abird-host-agent/service-placement-contract.json" \
					"${system_path}/etc/abird-host-agent/service-placement-contract.json" \
					"${host_agent_config_dir}/service-placement-contract.json"; do
					if [ -e "${evidence}" ] || [ -L "${evidence}" ]; then
						reject_generation_admission "placement evidence exists at ${evidence} but current placement validator is unavailable"
					fi
				done
			fi
			admission_programs+=("${current_projection_preflight}")
		else
			# Hosts which never enabled the agent have no authority to validate.
			# Retained evidence, including broken links, requires admission.
			for evidence in \
				"${current_system}/etc/abird-host-agent" \
				"${current_system}/sw/bin/abird-host-agent" \
				"${current_projection_preflight}" \
				"${current_system}/sw/bin/abird-host-agent-service-placement-preflight" \
				"${system_path}/etc/abird-host-agent" \
				"${system_path}/sw/bin/abird-host-agent" \
				"${system_path}/sw/bin/abird-host-agent-projection-preflight" \
				"${system_path}/sw/bin/abird-host-agent-service-placement-preflight" \
				"${host_agent_config_dir}" "${host_agent_state_dir}" "${host_agent_runtime_dir}"; do
				if [ -e "${evidence}" ] || [ -L "${evidence}" ]; then
					reject_generation_admission "host-agent evidence exists at ${evidence}; refusing automatic rollback because projection safety cannot be proven"
				fi
			done
			echo "[rollback-admission] no host-agent authority or state; proceeding with unmanaged-host rollback" >&2
		fi
	fi
fi

admission_index=0
for admission_program in "${admission_programs[@]}"; do
	admission_index=$((admission_index + 1))
	case "${admission_program##*/}" in
	*-service-placement-preflight) validator=placement ;;
	*-projection-preflight) validator=projection ;;
	*) validator=generation ;;
	esac
	printf '[generation-admission] checking %d/%d %s\n' "$admission_index" "${#admission_programs[@]}" "$validator" >&2
	if admission_output="$(ABIRD_HOST_AGENT_GENERATION_PREFLIGHT_OUTPUT=quiet "${admission_program}" "${system_path}" "${goal}" "${admission_mode}")"; then
		:
	else
		admission_rc="$?"
		if [ -n "${admission_output}" ]; then
			printf '%s\n' "${admission_output}" >&2
		fi
		reject_generation_admission "validator rejected ${system_path}" "${admission_rc}"
	fi
done
if [ "${#admission_programs[@]}" -gt 0 ]; then
	echo "[generation-admission] mode=${admission_mode} admitted ${system_path}" >&2
fi
export ABIRD_HOST_AGENT_GENERATION_ADMISSION_MODE="${admission_mode}"

legacy_target_current_system=""
if [ "${uses_current_dispatcher}" -eq 1 ] && [ "${admission_mode}" = rollback ]; then
	target_generation_preflight="${system_path}/sw/bin/abird-host-agent-generation-preflight"
	target_generation_registry="${system_path}/etc/abird-host-agent/generation-admission-registry.json"
	if ! { [ -e "${target_generation_preflight}" ] || [ -L "${target_generation_preflight}" ]; } &&
		! { [ -e "${target_generation_registry}" ] || [ -L "${target_generation_registry}" ]; }; then
		# The current dispatcher has already validated this pre-registry target's
		# complete authority in rollback mode. Let its legacy placement check
		# compare the target contract with itself so an older schema cannot reject
		# the already-admitted rollback. Every other target pre-switch check still
		# runs normally.
		legacy_target_current_system="${system_path}"
		echo "[rollback-admission] current dispatcher admitted pre-registry target; preserving target checks with its placement baseline" >&2
	fi
fi

if [ "${acquisition_gate}" -eq 1 ] && [ "${#admission_programs[@]}" -eq 0 ]; then
	for evidence in \
		"${system_path}/sw/bin/abird-host-agent-generation-preflight" \
		"${system_path}/etc/abird-host-agent/generation-admission-registry.json"; do
		if [ -e "${evidence}" ] || [ -L "${evidence}" ]; then
			echo "[generation-admission] current authority is absent; deferring candidate acquisition until first activation" >&2
			printf 'nixbot-candidate-acquisition=deferred\n'
			exit 0
		fi
	done
fi

EOF_GENERATION_ADMISSION
}

nixbot_activation_command() {
	local system_path="$1" goal="$2" persist_profile="$3" post_promote_bootloader_goal="$4" restart_managed="${5:-0}" admission_mode="${6:-normal}"

	nixbot_generation_admission_command "${system_path}" "${goal}" "${admission_mode}" || return "$?"
	printf 'persist_profile=%q\n' "${persist_profile}"
	printf 'post_promote_bootloader_goal=%q\n' "${post_promote_bootloader_goal}"
	printf 'restart_managed=%q\n' "${restart_managed}"
	cat <<'EOF_ACTIVATION'
nix_env_path="${system_path}/sw/bin/nix-env"

if [ -n "${legacy_target_current_system}" ]; then
	ABIRD_HOST_AGENT_CURRENT_SYSTEM="${legacy_target_current_system}" \
		NIXOS_INSTALL_BOOTLOADER=0 "${system_path}/bin/switch-to-configuration" "${goal}"
else
	(
		unset ABIRD_HOST_AGENT_CURRENT_SYSTEM
		NIXOS_INSTALL_BOOTLOADER=0 "${system_path}/bin/switch-to-configuration" "${goal}"
	)
fi

if [ "${persist_profile}" -eq 1 ]; then
	if [ ! -f "${system_path}/nixos-version" ]; then
		echo "system path is missing nixos-version after activation: ${system_path}" >&2
		exit 1
	fi
	if [ ! -x "${nix_env_path}" ]; then
		echo "system path is missing nix-env: ${nix_env_path}" >&2
		exit 1
	fi
	"${nix_env_path}" -p /nix/var/nix/profiles/system --set "${system_path}"
	if [ -n "${post_promote_bootloader_goal}" ]; then
		NIXOS_INSTALL_BOOTLOADER=1 "${system_path}/bin/switch-to-configuration" "${post_promote_bootloader_goal}"
	fi
fi

if [ "${restart_managed}" -eq 1 ]; then
	control="${system_path}/sw/bin/podman-composectl"
	registry="${system_path}/share/podman-compose/control-registry.json"
	if [ -x "${control}" ]; then
		NIX_PODMAN_COMPOSE_CONTROL_REGISTRY="${registry}" "${control}" restart-managed
	else
		echo "[managed-restart] no managed service control plane; skipping" >&2
	fi
fi
EOF_ACTIVATION
}

nixbot_activation_runner_command() {
	local activation_script="$1" activation_unit="$2" encoded_script="" runner_script="" result_file=""

	encoded_script="$(printf '%s' "${activation_script}" | base64 | tr -d '\n')"
	result_file="${NIXBOT_REMOTE_ACTIVATION_RESULT_DIR:-${REMOTE_NIXBOT_BASE}/activation-results}/${activation_unit}.result"
	# shellcheck disable=SC2016
	runner_script='set -o pipefail; result_file="$2"; result_dir="${result_file%/*}"; log_file="${result_file%.result}.log"; "$3" -d -m 0700 "$result_dir"; "$4" -f "$result_file" "$log_file"; tmp="${result_file}.tmp.$$"; printf "OutcomeSource=marker\nResult=running\nExecMainStatus=255\n" >"$tmp"; "$8" -f "$tmp" "$result_file"; set +e; printf %s "$1" | "$5" -d | "$6" -s 2>&1 | "$7" --output-error=warn-nopipe "$log_file"; pipeline_status=("${PIPESTATUS[@]}"); rc="${pipeline_status[2]}"; result=exit-code; [ "$rc" -ne 0 ] || result=success; tmp="${result_file}.tmp.$$"; printf "OutcomeSource=marker\nResult=%s\nExecMainStatus=%s\n" "$result" "$rc" >"$tmp"; "$8" -f "$tmp" "$result_file"; exit "$rc"'
	shell_quote_argv \
		"${REMOTE_SYSTEM_BASH}" \
		-c \
		"${runner_script}" \
		nixbot-activation \
		"${encoded_script}" \
		"${result_file}" \
		"${REMOTE_SYSTEM_BIN_DIR}/install" \
		"${REMOTE_SYSTEM_BIN_DIR}/rm" \
		"${REMOTE_SYSTEM_BIN_DIR}/base64" \
		"${REMOTE_SYSTEM_BASH}" \
		"${REMOTE_SYSTEM_BIN_DIR}/tee" \
		"${REMOTE_SYSTEM_BIN_DIR}/mv"
}

nixbot_activation_observer_command() {
	local activation_unit="$1" encoded_observer_script="" observer_max_polls="" observer_script="" observer_wrapper="" result_file=""

	result_file="${NIXBOT_REMOTE_ACTIVATION_RESULT_DIR:-${REMOTE_NIXBOT_BASE}/activation-results}/${activation_unit}.result"
	observer_max_polls=$(((NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS + NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS + 10) * 10))
	# The activation unit is submitted without attaching its lifetime to this
	# observer. If SSH disappears, only this log reader is lost; the target-local
	# runner keeps the activation lock and records the authoritative result.
	# shellcheck disable=SC2016
	observer_script='
result_file="$1"
activation_unit="$2"
systemctl_bin="$3"
tail_bin="$4"
sleep_bin="$5"
cat_bin="$6"
max_polls="$7"
log_file="${result_file%.result}.log"
result=running
exec_main_status=255
polls=0

read_outcome() {
	result=running
	exec_main_status=255
	[ -s "$result_file" ] || return 1
	while IFS= read -r line; do
		case "$line" in
		Result=*) result="${line#Result=}" ;;
		ExecMainStatus=*) exec_main_status="${line#ExecMainStatus=}" ;;
		esac
	done <"$result_file"
}

unit_is_terminal() {
	local active_state="" job="" load_state=""
	job="$("$systemctl_bin" show --property=Job --value "$activation_unit" 2>/dev/null || true)"
	[ -z "$job" ] || return 1
	load_state="$("$systemctl_bin" show --property=LoadState --value "$activation_unit" 2>/dev/null || true)"
	active_state="$("$systemctl_bin" show --property=ActiveState --value "$activation_unit" 2>/dev/null || true)"
	case "${load_state}:${active_state}" in
	not-found:* | *:inactive | *:failed) return 0 ;;
	*) return 1 ;;
	esac
}

wait_for_change() {
	polls=$((polls + 1))
	[ "$polls" -lt "$max_polls" ] || return 1
	"$sleep_bin" 0.1
}

while ! read_outcome; do
	if unit_is_terminal || ! wait_for_change; then
		read_outcome || exit 255
	fi
done

main_pid=0
while [ "$result" = running ]; do
	main_pid="$("$systemctl_bin" show --property=MainPID --value "$activation_unit" 2>/dev/null || true)"
	case "$main_pid" in
	"" | *[!0-9]*) main_pid=0 ;;
	esac
	[ "$main_pid" -le 0 ] || break
	read_outcome || true
	[ "$result" = running ] || break
	if unit_is_terminal || ! wait_for_change; then
		read_outcome || true
		break
	fi
done

while [ ! -e "$log_file" ] && [ "$result" = running ]; do
	read_outcome || true
	[ "$result" = running ] || break
	if unit_is_terminal || ! wait_for_change; then
		read_outcome || true
		break
	fi
done

if [ -e "$log_file" ]; then
	if [ "$main_pid" -gt 0 ]; then
		"$tail_bin" --pid="$main_pid" --lines=+1 --follow=name "$log_file" || true
	else
		"$cat_bin" "$log_file"
	fi
fi

read_outcome || true
case "$exec_main_status" in
"" | *[!0-9]*) exit 255 ;;
*) exit "$exec_main_status" ;;
esac
'
	encoded_observer_script="$(printf '%s' "${observer_script}" | base64 | tr -d '\n')"
	# Keep the multiline observer readable without relying on ANSI-C shell
	# quoting in the SSH command interpreted by the remote login shell.
	# shellcheck disable=SC2016
	observer_wrapper='set -o pipefail; printf %s "$1" | "$2" -d | "$3" -s -- "${@:4}"'
	shell_quote_argv \
		"${REMOTE_SYSTEM_BASH}" \
		-c \
		"${observer_wrapper}" \
		nixbot-activation-observer \
		"${encoded_observer_script}" \
		"${REMOTE_SYSTEM_BIN_DIR}/base64" \
		"${REMOTE_SYSTEM_BASH}" \
		"${result_file}" \
		"${activation_unit}" \
		"${REMOTE_SYSTEM_BIN_DIR}/systemctl" \
		"${REMOTE_SYSTEM_BIN_DIR}/tail" \
		"${REMOTE_SYSTEM_BIN_DIR}/sleep" \
		"${REMOTE_SYSTEM_BIN_DIR}/cat" \
		"${observer_max_polls}"
}

activation_goal_persists_profile() {
	local goal="$1"

	case "${goal}" in
	switch | boot) return 0 ;;
	*) return 1 ;;
	esac
}

host_boot_is_container() {
	local node="$1" configuration="" is_container=""

	configuration="$(host_nix_config_for "${node}")"

	if ! run_supervised_stdout_capture is_container "" \
		nix eval "${NIXBOT_BUILD_PLAN_NIX_ARGS[@]}" --option warn-dirty false --json --no-write-lock-file ".#nixosConfigurations.${configuration}.config.boot.isContainer"; then
		echo "Failed to evaluate boot.isContainer for ${node}" >&2
		return 2
	fi

	case "${is_container}" in
	true) return 0 ;;
	false) return 1 ;;
	*)
		echo "Unexpected boot.isContainer value for ${node}: ${is_container}" >&2
		return 2
		;;
	esac
}

activation_post_promote_bootloader_goal() {
	local node="$1" goal="$2" is_container_rc=0

	if ! activation_goal_persists_profile "${goal}"; then
		return 0
	fi

	if host_boot_is_container "${node}"; then
		is_container_rc=0
	else
		is_container_rc="$?"
	fi
	case "${is_container_rc}" in
	0)
		;;
	1)
		printf 'boot\n'
		;;
	*)
		return "${is_container_rc}"
		;;
	esac
}

nixbot_activation_systemd_run_properties() {
	printf -- '--property=%q --property=%q --property=%q --property=%q ' \
		"RuntimeMaxSec=${NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS}s" \
		"TimeoutStopSec=${NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS}s" \
		"KillMode=control-group" \
		"CollectMode=inactive-or-failed"
}

deploy_pre_activation_cancel_marker_file() {
	local node="$1" node_hash=""

	ensure_tmp_dir
	node_hash="$(printf '%s' "${node}" | sha256sum | cut -d ' ' -f 1)"
	printf '%s/%s.pre-activation-canceled\n' "${TMP_DEPLOY_JOB_DIR}" "${node_hash}"
}

mark_deploy_job_started() {
	NIXBOT_DEPLOY_STARTED=1
}

register_active_deploy() {
	local node="$1" registry_file=""

	registry_file="$(active_deploy_registry_file "${node}")"
	printf '%s\n' "${node}" >"${registry_file}"
}

unregister_active_deploy() {
	local node="$1" registry_file=""

	registry_file="$(active_deploy_registry_file "${node}")"
	rm -f "${registry_file}"
}

register_deploy_job_pid() {
	local node="$1" pid="$2" registry_file=""

	registry_file="$(deploy_job_registry_file "${pid}")"
	printf '%s\n' "${node}" >"${registry_file}"
}

mark_deploy_activation_started() {
	local node="$1" marker_file=""

	marker_file="$(deploy_activation_marker_file "${node}")"
	printf '%s\n' "${node}" >"${marker_file}"
}

mark_deploy_pre_switch_rejected() {
	local node="$1" marker_file=""

	marker_file="$(deploy_pre_switch_rejection_marker_file "${node}")"
	printf '%s\n' "${node}" >"${marker_file}"
}

deploy_jobs_started() {
	[ "${NIXBOT_DEPLOY_STARTED:-0}" -eq 1 ]
}

active_deploys_registered() {
	[ -n "${TMP_ACTIVE_DEPLOY_DIR:-}" ] || return 1
	[ -d "${TMP_ACTIVE_DEPLOY_DIR}" ] || return 1
	find "${TMP_ACTIVE_DEPLOY_DIR}" -type f -name '*.deploy' -print -quit 2>/dev/null | grep -q .
}

active_deploy_jobs_running() {
	active_deploys_registered || return 1
	jobs -pr 2>/dev/null | grep -q .
}

active_deploy_files() {
	[ -n "${TMP_ACTIVE_DEPLOY_DIR:-}" ] || return 0
	[ -d "${TMP_ACTIVE_DEPLOY_DIR}" ] || return 0
	find "${TMP_ACTIVE_DEPLOY_DIR}" -type f -name '*.deploy' -print 2>/dev/null | sort
}

wait_active_deploy_jobs_to_finish() {
	local active_pids=""

	[ "${NIXBOT_CANCEL_REMOTE_WAIT_DONE:-0}" -eq 0 ] || return 0
	if active_deploys_registered; then
		NIXBOT_CANCEL_ACTIVE_DEPLOYS_SEEN=1
	fi
	[ "${NIXBOT_CANCEL_ACTIVE_DEPLOYS_SEEN:-0}" -eq 1 ] || return 0
	while active_pids="$(jobs -pr 2>/dev/null || true)" && [ -n "${active_pids}" ]; do
		if force_cancel_requested; then
			return 1
		fi
		wait -n || true
	done

	NIXBOT_CANCEL_REMOTE_WAIT_DONE=1
	return 0
}

active_deploy_activation_units_running() {
	local file="" node="" unit_name="" check_cmd="" state=""

	while IFS= read -r file; do
		[ -n "${file}" ] || continue
		node="$(cat "${file}" 2>/dev/null || true)"
		[ -n "${node}" ] || continue
		unit_name="$(deploy_activation_unit_name "${node}")"
		printf -v check_cmd 'systemctl show --property=ActiveState --value %q 2>/dev/null || true' "${unit_name}"
		if ! state="$(run_host_root_command "${node}" "${check_cmd}" 2>/dev/null)"; then
			continue
		fi
		case "${state}" in
		active | activating | reloading | deactivating)
			return 0
			;;
		esac
	done < <(active_deploy_files)

	return 1
}

host_deploy_activation_unit_running() {
	local node="$1" unit_name="" check_cmd="" state=""

	unit_name="$(deploy_activation_unit_name "${node}")"
	printf -v check_cmd 'systemctl show --property=ActiveState --value %q 2>/dev/null || true' "${unit_name}"
	if ! state="$(run_host_root_command "${node}" "${check_cmd}" 2>/dev/null)"; then
		return 1
	fi
	case "${state}" in
	active | activating | reloading | deactivating)
		return 0
		;;
	esac

	return 1
}

deploy_activation_unit_state() {
	local node="$1" unit_name="" check_cmd="" state=""

	unit_name="$(deploy_activation_unit_name "${node}")"
	printf -v check_cmd 'systemctl show --property=ActiveState --value %q 2>/dev/null || true' "${unit_name}"
	state="$(run_host_root_command "${node}" "${check_cmd}" 2>/dev/null)" || return 1
	printf '%s' "${state}"
}

host_deploy_reached_activation() {
	local node="$1"

	if [ -s "$(deploy_activation_marker_file "${node}")" ]; then
		return 0
	fi
	host_deploy_activation_unit_running "${node}"
}

host_deploy_was_rejected_before_switch() {
	local node="$1"

	[ -s "$(deploy_pre_switch_rejection_marker_file "${node}")" ]
}

host_deploy_requires_rollback() {
	local node="$1"

	if host_deploy_was_rejected_before_switch "${node}"; then
		return 1
	fi
	host_deploy_reached_activation "${node}"
}

terminate_pre_activation_deploy_jobs() {
	local failed_node="$1" file="" pid="" node=""
	local -a canceled_pids=()

	[ -n "${TMP_DEPLOY_JOB_DIR:-}" ] || return 0
	[ -d "${TMP_DEPLOY_JOB_DIR}" ] || return 0

	while IFS= read -r file; do
		[ -n "${file}" ] || continue
		pid="$(basename "${file}" .job)"
		[ -n "${pid}" ] || continue
		kill -0 "${pid}" 2>/dev/null || continue
		node="$(cat "${file}" 2>/dev/null || true)"
		[ -n "${node}" ] || continue
		[ "${node}" != "${failed_node}" ] || continue
		if host_deploy_reached_activation "${node}"; then
			echo "Deploy failed on ${failed_node}; leaving ${node} activation to finish" >&2
			continue
		fi
		NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS=$((NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS + 1))
		: >"$(deploy_pre_activation_cancel_marker_file "${node}")"
		echo "Deploy failed on ${failed_node}; canceling pre-activation deploy for ${node}" >&2
		terminate_pid_tree "${pid}" TERM
		canceled_pids+=("${pid}")
	done < <(find "${TMP_DEPLOY_JOB_DIR}" -type f -name '*.job' -print 2>/dev/null | sort)

	[ "${#canceled_pids[@]}" -gt 0 ] || return 0
	sleep "${NIXBOT_CANCEL_TERM_GRACE_SECS}"
	for pid in "${canceled_pids[@]}"; do
		kill -0 "${pid}" 2>/dev/null || continue
		terminate_pid_tree "${pid}" KILL
	done
}

run_active_deploy_activation_unit_command() {
	local action="$1" file="" node="" unit_name="" command=""

	while IFS= read -r file; do
		[ -n "${file}" ] || continue
		node="$(cat "${file}" 2>/dev/null || true)"
		[ -n "${node}" ] || continue
		unit_name="$(deploy_activation_unit_name "${node}")"
		case "${action}" in
		stop)
			printf -v command 'systemctl --no-block stop %q' "${unit_name}"
			;;
		kill)
			printf -v command 'systemctl kill --kill-who=all --signal=KILL %q' "${unit_name}"
			;;
		*)
			die "Unsupported active deploy activation unit action: ${action}"
			;;
		esac
		run_host_root_command "${node}" "${command}" >/dev/null 2>&1 || true
	done < <(active_deploy_files)
}

cancel_active_deploy_activation_units() {
	local start_epoch="" now_epoch=""

	active_deploys_registered || return 0

	run_active_deploy_activation_unit_command stop

	start_epoch="$(date +%s)"
	while active_deploy_activation_units_running; do
		now_epoch="$(date +%s)"
		if [ $((now_epoch - start_epoch)) -ge "${NIXBOT_REMOTE_CANCEL_GRACE_SECS}" ]; then
			break
		fi
		sleep 1
	done

	if active_deploy_activation_units_running; then
		run_active_deploy_activation_unit_command kill
	fi
}

collect_descendant_pids() {
	local pid="$1" child=""

	[ -n "${pid}" ] || return 0
	kill -0 "${pid}" 2>/dev/null || return 0
	printf '%s\n' "${pid}"

	while IFS= read -r child; do
		[ -n "${child}" ] || continue
		collect_descendant_pids "${child}"
	done < <(pgrep -P "${pid}" 2>/dev/null || true)
}

terminate_pid_tree() {
	local root_pid="$1" signal_name="$2" pid="" index=0
	local -a pids=()

	mapfile -t pids < <(collect_descendant_pids "${root_pid}" | awk '!seen[$0]++')
	[ "${#pids[@]}" -gt 0 ] || return 0

	for ((index = ${#pids[@]} - 1; index >= 0; index--)); do
		pid="${pids[${index}]}"
		kill "-${signal_name}" "${pid}" >/dev/null 2>&1 || true
	done
}

terminate_ssh_control_masters() {
	local signal_name="$1" pid=""
	local -a control_master_pids=()

	[ -n "${TMP_SSH_DIR:-}" ] || return 0
	[ -d "${TMP_SSH_DIR}" ] || return 0

	mapfile -t control_master_pids < <(pgrep -f -- "${TMP_SSH_DIR}/cm-" 2>/dev/null || true)
	for pid in "${control_master_pids[@]}"; do
		[ -n "${pid}" ] || continue
		[ "${pid}" != "$$" ] || continue
		terminate_pid_tree "${pid}" "${signal_name}"
	done
}

terminate_nixbot_process_group_wrappers() {
	local signal_name="$1" pid="" pgid="" args=""

	[ -n "${NIXBOT_PROCESS_GROUP:-}" ] || return 0
	[ -n "${NIXBOT_PARENT_PROCESS_GROUP:-}" ] || return 0
	[ "${NIXBOT_PROCESS_GROUP}" != "${NIXBOT_PARENT_PROCESS_GROUP}" ] || return 0
	[ -n "${NIXBOT_SCRIPT_PATH:-}" ] || return 0

	while read -r pid pgid args; do
		[ -n "${pid}" ] || continue
		[ "${pid}" != "$$" ] || continue
		[ "${pgid}" = "${NIXBOT_PROCESS_GROUP}" ] || continue
		case "${args}" in
		*" ${NIXBOT_SCRIPT_PATH} "* | *" ${NIXBOT_SCRIPT_PATH}")
			kill "-${signal_name}" "${pid}" >/dev/null 2>&1 || true
			;;
		esac
	done < <(ps -eo pid=,pgid=,args= 2>/dev/null || true)
}

terminate_background_jobs() {
	local mode="${1:-term}" signal_name="TERM"
	local -a job_pids=()

	mapfile -t job_pids < <(jobs -pr 2>/dev/null || true)
	if [ "${mode}" = "force" ]; then
		signal_name="KILL"
	fi

	terminate_ssh_control_masters "${signal_name}"
	terminate_nixbot_process_group_wrappers "${signal_name}"
	[ "${#job_pids[@]}" -gt 0 ] || return 0

	for pid in "${job_pids[@]}"; do
		terminate_pid_tree "${pid}" "${signal_name}"
	done

	if [ "${signal_name}" != "KILL" ]; then
		sleep "${NIXBOT_CANCEL_TERM_GRACE_SECS}"
		terminate_ssh_control_masters KILL
		terminate_nixbot_process_group_wrappers KILL
		for pid in "${job_pids[@]}"; do
			kill -0 "${pid}" 2>/dev/null || continue
			terminate_pid_tree "${pid}" KILL
		done
	fi

	wait "${job_pids[@]}" >/dev/null 2>&1 || true
}

ensure_tmp_dir() {
	if [ -n "${NIXBOT_TMP_DIR}" ]; then
		return
	fi
	ensure_runtime_work_dir
	NIXBOT_TMP_DIR="${RUNTIME_WORK_DIR}"

	# Runtime-only material stays out of diagnostics. The diag directory is safe
	# to retain directly on failure without a sanitization pass.
	TMP_SECRETS_DIR="${NIXBOT_TMP_DIR}/secrets"
	TMP_SSH_DIR="${NIXBOT_TMP_DIR}/ssh"
	TMP_TARGET_DIR="${NIXBOT_TMP_DIR}/target-tmp"
	TMP_STDERR_DIR="${NIXBOT_DIAG_DIR}/stderr"
	TMP_STDOUT_DIR="${NIXBOT_TMP_DIR}/stdout"
	TMP_BUILD_RESULTS_DIR="${NIXBOT_TMP_DIR}/build-results"
	TMP_BUILD_PLAN_DIR="${NIXBOT_TMP_DIR}/build-plans"
	TMP_TF_ARTIFACT_DIR="$(phase_artifact_dir_path "${NIXBOT_TMP_DIR}" "tf")"
	TMP_ACTIVE_DEPLOY_DIR="${NIXBOT_TMP_DIR}/active-deploys"
	TMP_DEPLOY_JOB_DIR="${NIXBOT_TMP_DIR}/deploy-jobs"
	TMP_STATE_LOCK_DIR="${NIXBOT_TMP_DIR}/state-locks"
	NIXBOT_TTY_LOCK_DIR="${NIXBOT_TMP_DIR}/ssh-tty.lock"
	mkdir -p \
		"${TMP_SECRETS_DIR}" \
		"${TMP_SSH_DIR}" \
		"${TMP_TARGET_DIR}" \
		"${TMP_STDERR_DIR}" \
		"${TMP_STDOUT_DIR}" \
		"${TMP_BUILD_RESULTS_DIR}" \
		"${TMP_BUILD_PLAN_DIR}" \
		"${TMP_TF_ARTIFACT_DIR}" \
		"${TMP_ACTIVE_DEPLOY_DIR}" \
		"${TMP_DEPLOY_JOB_DIR}" \
		"${TMP_STATE_LOCK_DIR}"
	ensure_phase_artifact_dirs "${NIXBOT_DIAG_DIR}" tf
}

tmp_runtime_dir_path() {
	local area="$1"

	ensure_tmp_dir
	case "${area}" in
	secrets) printf '%s\n' "${TMP_SECRETS_DIR}" ;;
	ssh) printf '%s\n' "${TMP_SSH_DIR}" ;;
	target) printf '%s\n' "${TMP_TARGET_DIR}" ;;
	stderr) printf '%s\n' "${TMP_STDERR_DIR}" ;;
	stdout) printf '%s\n' "${TMP_STDOUT_DIR}" ;;
	build-results) printf '%s\n' "${TMP_BUILD_RESULTS_DIR}" ;;
	build-plans) printf '%s\n' "${TMP_BUILD_PLAN_DIR}" ;;
	tf) printf '%s\n' "${TMP_TF_ARTIFACT_DIR}" ;;
	*)
		die "Unsupported temp runtime area: ${area}"
		;;
	esac
}

tmp_runtime_mktemp() {
	local area="$1" pattern="$2"

	mktemp "$(tmp_runtime_dir_path "${area}")/${pattern}"
}

runtime_state_file() {
	local state_name="$1"

	ensure_tmp_dir
	printf '%s/%s\n' "${NIXBOT_TMP_DIR}" "${state_name}"
}

runtime_state_lock_dir() {
	local state_name="$1"

	ensure_tmp_dir
	printf '%s/%s.lock\n' "${TMP_STATE_LOCK_DIR}" "${state_name}"
}

acquire_runtime_state_lock() {
	local state_name="$1" lock_dir="" lock_pid="" lock_deadline=0

	lock_dir="$(runtime_state_lock_dir "${state_name}")"
	lock_deadline=$((SECONDS + NIXBOT_STATE_LOCK_TIMEOUT))
	while ! mkdir "${lock_dir}" 2>/dev/null; do
		if [ "${SECONDS}" -ge "${lock_deadline}" ]; then
			lock_pid=""
			if [ -f "${lock_dir}/pid" ]; then
				lock_pid="$(<"${lock_dir}/pid")"
			fi

			if [ -n "${lock_pid}" ] && kill -0 "${lock_pid}" 2>/dev/null; then
				die "Timed out waiting for runtime state lock ${lock_dir} held by pid ${lock_pid}"
			fi

			echo "Removing stale runtime state lock: ${lock_dir}" >&2
			rm -rf "${lock_dir}" 2>/dev/null || true
			lock_deadline=$((SECONDS + NIXBOT_STATE_LOCK_TIMEOUT))
			continue
		fi

		sleep 0.05
	done

	printf '%s\n' "${BASHPID}" >"${lock_dir}/pid"
}

release_runtime_state_lock() {
	local state_name="$1" lock_dir=""

	lock_dir="$(runtime_state_lock_dir "${state_name}")"
	rm -rf "${lock_dir}" 2>/dev/null || true
}

with_runtime_state_lock() {
	local state_name="$1" rc=0
	shift

	acquire_runtime_state_lock "${state_name}"
	if "$@"; then
		rc=0
	else
		rc="$?"
	fi
	release_runtime_state_lock "${state_name}"
	return "${rc}"
}

line_state_cache_contains() {
	local cache="$1" item="$2"

	case " ${cache} " in
	*" ${item} "*) return 0 ;;
	esac
	return 1
}

line_state_file_contains() {
	local state_file="$1" item="$2"

	[ -f "${state_file}" ] || return 1
	grep -Fxq -- "${item}" "${state_file}"
}

line_state_contains_locked() {
	local state_name="$1" item="$2" cache_name="$3" state_file=""
	# shellcheck disable=SC2178
	local -n cache_ref="${cache_name}"

	if line_state_cache_contains "${cache_ref}" "${item}"; then
		return 0
	fi

	state_file="$(runtime_state_file "${state_name}")"
	if line_state_file_contains "${state_file}" "${item}"; then
		cache_ref="${cache_ref}${cache_ref:+ }${item}"
		return 0
	fi

	return 1
}

line_state_contains() {
	local state_name="$1" item="$2" cache_name="$3"

	with_runtime_state_lock \
		"${state_name}" \
		line_state_contains_locked \
		"${state_name}" \
		"${item}" \
		"${cache_name}"
}

line_state_mark_locked() {
	local state_name="$1" item="$2" cache_name="$3" state_file=""
	# shellcheck disable=SC2178
	local -n cache_ref="${cache_name}"

	if ! line_state_cache_contains "${cache_ref}" "${item}"; then
		cache_ref="${cache_ref}${cache_ref:+ }${item}"
	fi

	state_file="$(runtime_state_file "${state_name}")"
	if ! line_state_file_contains "${state_file}" "${item}"; then
		printf '%s\n' "${item}" >>"${state_file}" || return 1
	fi
}

line_state_mark() {
	local state_name="$1" item="$2" cache_name="$3"

	with_runtime_state_lock \
		"${state_name}" \
		line_state_mark_locked \
		"${state_name}" \
		"${item}" \
		"${cache_name}"
}

line_state_mark_new_locked() {
	local state_name="$1" item="$2" cache_name="$3" state_file=""
	# shellcheck disable=SC2178
	local -n cache_ref="${cache_name}"

	state_file="$(runtime_state_file "${state_name}")"
	if line_state_cache_contains "${cache_ref}" "${item}"; then
		return 1
	fi

	if line_state_file_contains "${state_file}" "${item}"; then
		cache_ref="${cache_ref}${cache_ref:+ }${item}"
		return 1
	fi

	cache_ref="${cache_ref}${cache_ref:+ }${item}"
	printf '%s\n' "${item}" >>"${state_file}" || return 1
	return 0
}

line_state_mark_new() {
	local state_name="$1" item="$2" cache_name="$3"

	with_runtime_state_lock \
		"${state_name}" \
		line_state_mark_new_locked \
		"${state_name}" \
		"${item}" \
		"${cache_name}"
}

line_state_clear_locked() {
	local state_name="$1" item="$2" cache_name="$3"
	local state_file="" tmp_file="" line="" rebuilt_cache=""
	# shellcheck disable=SC2178
	local -n cache_ref="${cache_name}"

	for line in ${cache_ref}; do
		[ "${line}" = "${item}" ] && continue
		rebuilt_cache="${rebuilt_cache}${rebuilt_cache:+ }${line}"
	done
	cache_ref="${rebuilt_cache}"

	state_file="$(runtime_state_file "${state_name}")"
	[ -f "${state_file}" ] || return 0

	if ! tmp_file="$(mktemp "${state_file}.tmp.XXXXXX")"; then
		return 1
	fi
	while IFS= read -r line; do
		[ -n "${line}" ] || continue
		[ "${line}" = "${item}" ] && continue
		printf '%s\n' "${line}" >>"${tmp_file}" || {
			rm -f "${tmp_file}"
			return 1
		}
	done <"${state_file}"
	mv "${tmp_file}" "${state_file}" || {
		rm -f "${tmp_file}"
		return 1
	}
}

line_state_clear() {
	local state_name="$1" item="$2" cache_name="$3"

	with_runtime_state_lock \
		"${state_name}" \
		line_state_clear_locked \
		"${state_name}" \
		"${item}" \
		"${cache_name}"
}

runtime_namespace_root() {
	if [ -d "/dev/shm" ] && [ -w "/dev/shm" ]; then
		printf '%s\n' "${RUNTIME_WORK_ROOT}"
	else
		printf '%s\n' "${RUNTIME_WORK_FALLBACK_ROOT}"
	fi
}

host_local_lock_path() {
	printf '%s\n' "${NIXBOT_HOST_LOCAL_LOCK_PATH}"
}

host_local_lock_wait_secs() {
	printf '%s\n' "$((NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS + NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS))"
}

prepare_host_local_lock_path() {
	local lock_path="${1:-$(host_local_lock_path)}"

	install -d -m 0755 "${lock_path}" || die "Failed to create nixbot host-local lock directory: ${lock_path}"
	[ -d "${lock_path}" ] || die "Nixbot host-local lock path is not a directory: ${lock_path}"
}

action_needs_host_local_lock() {
	case "${ACTION}" in
	run | deploy | build | dev-build | tf | tf-dns | tf-platform | tf-apps | clean | tf/*)
		return 0
		;;
	esac
	return 1
}

action_should_acquire_host_local_lock() {
	[ "${SKIP_HOST_LOCAL_ACTION_LOCK:-0}" -eq 0 ] || return 1
	action_needs_host_local_lock
}

release_host_local_lock() {
	local fd=""

	fd="${NIXBOT_HOST_LOCAL_LOCK_FD:-}"
	[ -n "${fd}" ] || return 0
	eval "exec ${fd}>&-" || true
	NIXBOT_HOST_LOCAL_LOCK_FD=""
}

acquire_host_local_lock() {
	local label="${1:-${ACTION:-nixbot}}" lock_path="" fd=""
	local wait_start_epoch="" resume_epoch="" elapsed_secs=""

	if [ -n "${NIXBOT_HOST_LOCAL_LOCK_FD:-}" ]; then
		return 0
	fi

	lock_path="$(host_local_lock_path)"
	prepare_host_local_lock_path "${lock_path}"
	exec {fd}<"${lock_path}" || die "Failed to open nixbot host-local lock directory: ${lock_path}"

	if ! flock -n "${fd}"; then
		wait_start_epoch="$(date +%s)"
		echo "==> nixbot: waiting for another host-local nixbot action before ${label} at $(format_epoch "${wait_start_epoch}")" >&2
		if ! flock "${fd}"; then
			eval "exec ${fd}>&-" || true
			return 1
		fi
		resume_epoch="$(date +%s)"
		elapsed_secs="$(elapsed_seconds "${wait_start_epoch}" "${resume_epoch}")"
		echo "==> nixbot: previous host-local nixbot action finished after ${elapsed_secs}s; proceeding with ${label} at $(format_epoch "${resume_epoch}")" >&2
	fi

	NIXBOT_HOST_LOCAL_LOCK_FD="${fd}"
}

host_local_activation_lock_command() {
	local target_cmd="$1" lock_wait_secs="" lock_path="" lock_runner=""

	if [ -n "${NIXBOT_HOST_LOCAL_LOCK_FD:-}" ] &&
		{ [ "${PREP_DEPLOY_LOCAL_EXEC:-0}" -eq 1 ] || [ "${PREP_DEPLOY_SELF_TARGET:-0}" -eq 1 ]; }; then
		printf '%s\n' "${target_cmd}"
		return
	fi

	lock_wait_secs="$(host_local_lock_wait_secs)"
	lock_path="$(host_local_lock_path)"
	# Keep lock preparation and acquisition in one argv command. Callers place
	# this complete command beneath systemd-run; emitting a top-level `&&` here
	# would let the shell run the activation outside the supervised unit.
	# shellcheck disable=SC2016
	lock_runner="$(
		shell_quote_argv \
			"${REMOTE_SYSTEM_BASH}" \
			-c \
			'set -Eeuo pipefail; install_cmd="$1"; flock_cmd="$2"; lock_path="$3"; lock_wait_secs="$4"; shift 4; "$install_cmd" -d -m 0755 "$lock_path"; exec "$flock_cmd" -w "$lock_wait_secs" "$lock_path" "$@"' \
			nixbot-activation-lock \
			"${REMOTE_SYSTEM_BIN_DIR}/install" \
			"${REMOTE_SYSTEM_BIN_DIR}/flock" \
			"${lock_path}" \
			"${lock_wait_secs}"
	)"
	printf '%s %s\n' "${lock_runner}" "${target_cmd}"
}

ensure_runtime_work_dir() {
	local namespace_root="" run_id="" run_dir_template=""

	if [ -n "${RUNTIME_WORK_DIR}" ]; then
		if [ -z "${NIXBOT_DIAG_DIR}" ]; then
			run_id="$(basename "${RUNTIME_WORK_DIR}")"
			run_id="${run_id#run-}"
			NIXBOT_DIAG_DIR="$(dirname "${RUNTIME_WORK_DIR}")/diag-${run_id}"
		fi
		mkdir -p "${NIXBOT_DIAG_DIR}" || die "Failed to create diagnostic directory: ${NIXBOT_DIAG_DIR}"
		return 0
	fi

	namespace_root="$(runtime_namespace_root)"
	mkdir -p "${namespace_root}" || die "Failed to create nixbot runtime namespace: ${namespace_root}"
	run_dir_template="${namespace_root}/run-XXXXXX"
	RUNTIME_WORK_DIR="$(mktemp -d "${run_dir_template}")" || die "Failed to create runtime directory under ${namespace_root}"
	run_id="$(basename "${RUNTIME_WORK_DIR}")"
	run_id="${run_id#run-}"
	NIXBOT_DIAG_DIR="${namespace_root}/diag-${run_id}"
	mkdir -p "${NIXBOT_DIAG_DIR}" || die "Failed to create diagnostic directory: ${NIXBOT_DIAG_DIR}"
}

cleanup_stale_runtime_dirs() {
	local scan_root="" path=""

	scan_root="${RUNTIME_WORK_ROOT}"
	if [ -d "${scan_root}" ]; then

		while IFS= read -r path; do
			[ -n "${path}" ] || continue
			rm -rf "${path}" || true
		done < <(
			find "${scan_root}" -maxdepth 1 -mindepth 1 -type d \
				\( -name 'run-*' -o -name 'diag-*' \) \
				-mtime +3 -print 2>/dev/null
		)
		rmdir "${scan_root}" 2>/dev/null || true
	fi

	scan_root="${RUNTIME_WORK_FALLBACK_ROOT}"
	if [ -d "${scan_root}" ]; then

		while IFS= read -r path; do
			[ -n "${path}" ] || continue
			rm -rf "${path}" || true
		done < <(
			find "${scan_root}" -maxdepth 1 -mindepth 1 -type d \
				-name 'run-*' \
				-mtime +3 -print 2>/dev/null
		)
		rmdir "${scan_root}" 2>/dev/null || true
	fi

	for scan_root in "/dev/shm" "${TMPDIR:-/tmp}"; do
		[ -d "${scan_root}" ] || continue

		while IFS= read -r path; do
			[ -n "${path}" ] || continue
			rm -rf "${path}" || true
		done < <(
			find "${scan_root}" -maxdepth 1 -mindepth 1 -type d \
				-name 'nixbot-run.*' \
				-mtime +3 -print 2>/dev/null
		)
	done

	scan_root="${NIXBOT_DIAG_KEEP_ROOT}"
	if [ -d "${scan_root}" ]; then
		while IFS= read -r path; do
			[ -n "${path}" ] || continue
			rm -rf "${path}" || true
		done < <(
			find "${scan_root}" -maxdepth 1 -mindepth 1 -type d \
				-name 'diag-*' \
				-mtime +3 -print 2>/dev/null
		)
		while IFS= read -r path; do
			[ -n "${path}" ] || continue
			rmdir "${path}" 2>/dev/null || true
		done < <(
			find "${scan_root}" -maxdepth 1 -mindepth 1 -type d \
				-name 'diag-*' \
				-empty -print 2>/dev/null
		)
		rmdir "${scan_root}" 2>/dev/null || true
	fi
}

dir_has_regular_files() {
	local dir="$1"

	[ -d "${dir}" ] || return 1
	find "${dir}" -type f -print -quit 2>/dev/null | grep -q .
}

keep_diag_dir() {
	local keep_dir=""

	[ "${NIXBOT_DIAG_REPORTED:-0}" -eq 0 ] || return 0
	[ -n "${NIXBOT_DIAG_DIR:-}" ] || return 0
	[ -d "${NIXBOT_DIAG_DIR}" ] || return 0

	if ! dir_has_regular_files "${NIXBOT_DIAG_DIR}"; then
		rm -rf "${NIXBOT_DIAG_DIR}"
		rmdir "${NIXBOT_DIAG_KEEP_ROOT}" 2>/dev/null || true
		return 0
	fi

	keep_dir="${NIXBOT_DIAG_KEEP_ROOT}/$(basename "${NIXBOT_DIAG_DIR}")"
	if [ "${NIXBOT_DIAG_DIR}" != "${keep_dir}" ]; then
		if [ -e "${keep_dir}" ]; then
			keep_dir="${keep_dir}.$(date +%s).$$"
		fi
		if mkdir -p "${NIXBOT_DIAG_KEEP_ROOT}" && mv "${NIXBOT_DIAG_DIR}" "${keep_dir}"; then
			NIXBOT_DIAG_DIR="${keep_dir}"
		else
			echo "warning: failed to move diagnostics to ${keep_dir}; keeping ${NIXBOT_DIAG_DIR}" >&2
		fi
	fi
	printf '\nLogs kept at: %s\n' "${NIXBOT_DIAG_DIR}" >&2
	NIXBOT_DIAG_REPORTED=1
}

keep_diag_on_failure() {
	NIXBOT_KEEP_DIAG_ON_FAILURE=1
}

##### Repo Workspace #####

repo_worktree_file_path() {
	local relative_path="$1"

	printf '%s/%s\n' "${REPO_WORKTREE_ROOT%/}" "${relative_path}"
}

repo_worktree_script_path() {
	repo_worktree_file_path "${REPO_DEPLOY_SCRIPT_REL}"
}

repo_relative_path() {
	local path="$1" root="$2" resolved_path="" resolved_root=""

	[ -n "${path}" ] || return 1
	[ -n "${root}" ] || return 1
	resolved_path="$(readlink -f "${path}" 2>/dev/null || true)"
	resolved_root="$(readlink -f "${root}" 2>/dev/null || true)"
	[ -n "${resolved_path}" ] || resolved_path="${path}"
	[ -n "${resolved_root}" ] || resolved_root="${root}"

	if [ "${resolved_path}" = "${resolved_root}" ]; then
		printf '.\n'
		return 0
	fi
	case "${resolved_path}" in
	"${resolved_root}/"*)
		printf '%s\n' "${resolved_path#"${resolved_root}/"}"
		return 0
		;;
	esac

	return 1
}

cleanup_repo_worktree() {
	if [ -z "${REPO_WORKTREE_ROOT}" ] || [ -z "${REPO_ROOT}" ]; then
		return 0
	fi

	acquire_repo_root_lock
	if [ -d "${REPO_WORKTREE_ROOT}" ]; then
		case "$(pwd -P 2>/dev/null || true)" in
		"${REPO_WORKTREE_ROOT}" | "${REPO_WORKTREE_ROOT}/"*)
			cd /
			;;
		esac
		git -C "${REPO_ROOT}" worktree remove --force "${REPO_WORKTREE_ROOT}" >/dev/null 2>&1 || rm -rf "${REPO_WORKTREE_ROOT}"
		git -C "${REPO_ROOT}" worktree prune >/dev/null 2>&1 || true
	fi
	release_repo_root_lock
}

prepare_dev_build_workspace() {
	local current_repo_root=""

	current_repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
	[ -n "${current_repo_root}" ] || die "dev-build must be run from inside a Git checkout"
	cd "${current_repo_root}"
}

warn_if_unstaged_changes_ignored() {
	local repo_root="$1" untracked_path=""

	if ! git -C "${repo_root}" diff --quiet --no-ext-diff --; then
		echo "warning: --dirty-staged ignores unstaged tracked changes" >&2
	fi

	untracked_path="$(git -C "${repo_root}" ls-files --others --exclude-standard | sed -n '1p')"
	if [ -n "${untracked_path}" ]; then
		echo "warning: --dirty-staged ignores unstaged untracked files" >&2
	fi
}

write_staged_patch_from_repo() {
	local repo_root="$1" patch_file="$2"

	if git -C "${repo_root}" diff --cached --quiet --no-ext-diff --; then
		return 2
	fi

	git -C "${repo_root}" diff --cached --binary --full-index --no-ext-diff >"${patch_file}" ||
		die "Failed to prepare staged patch from ${repo_root}"
	[ -s "${patch_file}" ] || die "Staged patch was empty: ${patch_file}"
}

capture_dirty_staged_patch_stdin() {
	[ "${DIRTY_STAGED_PATCH_STDIN}" -eq 1 ] || return 0
	[ -z "${DIRTY_STAGED_PATCH_FILE}" ] || return 0

	[ ! -t 0 ] || die "--dirty-staged patch payload must be provided on stdin"
	ensure_tmp_dir
	DIRTY_STAGED_PATCH_FILE="$(tmp_runtime_mktemp target "dirty-staged-stdin.XXXXXX.patch")"
	cat >"${DIRTY_STAGED_PATCH_FILE}" || die "Failed to read --dirty-staged patch payload"
	[ -s "${DIRTY_STAGED_PATCH_FILE}" ] || die "--dirty-staged patch payload was empty"
}

prepare_local_dirty_staged_patch() {
	local rc=0

	ensure_tmp_dir
	DIRTY_STAGED_PATCH_FILE="$(tmp_runtime_mktemp target "dirty-staged.XXXXXX.patch")"
	warn_if_unstaged_changes_ignored "${REPO_ROOT}"
	if write_staged_patch_from_repo "${REPO_ROOT}" "${DIRTY_STAGED_PATCH_FILE}"; then
		return 0
	else
		rc="$?"
	fi
	if [ "${rc}" -eq 2 ]; then
		rm -f "${DIRTY_STAGED_PATCH_FILE}"
		DIRTY_STAGED_PATCH_FILE=""
		echo "No staged changes to overlay; continuing with committed state" >&2
		return 2
	fi
	return "${rc}"
}

validate_dirty_staged_base() {
	local target_ref="$1" target_commit="" base_commit=""

	[ "${OVERLAY_STAGED}" -eq 1 ] || return 0

	target_commit="$(git -C "${REPO_ROOT}" rev-parse --verify "${target_ref}^{commit}" 2>/dev/null)" ||
		die "Requested repo target not available: ${target_ref}"

	if [ -z "${DIRTY_STAGED_BASE_SHA}" ] && [ "${REPO_ROOT_MANAGED}" -eq 0 ]; then
		DIRTY_STAGED_BASE_SHA="$(git -C "${REPO_ROOT}" rev-parse --verify HEAD)"
	fi

	[ -n "${DIRTY_STAGED_BASE_SHA}" ] ||
		die "--dirty-staged requires a base commit for managed repo worktrees"

	base_commit="$(git -C "${REPO_ROOT}" rev-parse --verify "${DIRTY_STAGED_BASE_SHA}^{commit}" 2>/dev/null)" ||
		die "--dirty-staged base commit is unavailable: ${DIRTY_STAGED_BASE_SHA}"

	[ "${target_commit}" = "${base_commit}" ] ||
		die "--dirty-staged patch is based on ${base_commit}, but requested target is ${target_commit}"
}

overlay_dirty_staged_patch_to_worktree() {
	local rc=0

	[ "${OVERLAY_STAGED}" -eq 1 ] || return 0

	capture_dirty_staged_patch_stdin
	if [ -z "${DIRTY_STAGED_PATCH_FILE}" ]; then
		if [ "${REPO_ROOT_MANAGED}" -eq 0 ]; then
			if prepare_local_dirty_staged_patch; then
				:
			else
				rc="$?"
				[ "${rc}" -eq 2 ] && return 0
				return "${rc}"
			fi
		else
			die "--dirty-staged on a managed repo requires a staged patch payload"
		fi
	fi

	echo "Overlaying staged changes into worktree..." >&2
	git -C "${REPO_WORKTREE_ROOT}" apply --index --binary --allow-empty "${DIRTY_STAGED_PATCH_FILE}" ||
		die "Failed to overlay staged changes into repo worktree"
}

resolve_ci_trigger_connection() {
	local requested_host="${CI_TRIGGER_HOST}" inventory_host="" target_json=""
	local -A target_fields=()

	[ -n "${requested_host}" ] || die "CI controller host is not configured"
	inventory_host="$(inventory_host_for_role "${requested_host}")" ||
		die "Cannot resolve CI controller ${requested_host} to one inventory endpoint"
	if ! jq -e --arg host "${inventory_host}" 'has($host)' <<<"${NIXBOT_HOSTS_JSON}" >/dev/null; then
		# Preserve the explicit raw --ci-host escape hatch.
		[ "${CI_TRIGGER_HOST_EXPLICIT:-0}" -eq 1 ] ||
			die "CI controller ${requested_host} is not present in tracked inventory"
		return 0
	fi

	target_json="$(resolve_deploy_target "${inventory_host}")" || return 1
	json_object_to_bash_map "${target_json}" target_fields || return 1
	CI_TRIGGER_INVENTORY_HOST="${inventory_host}"
	CI_TRIGGER_HOST="${target_fields[target]}"
	CI_TRIGGER_PORT="${target_fields[port]:-22}"
	CI_TRIGGER_PROXY_COMMAND="${target_fields[proxyCommand]:-}"
	CI_TRIGGER_PROXY_CHAIN="$(resolve_proxy_chain "${target_fields[proxyJump]:-}")" || return 1
	if [ -z "${CI_TRIGGER_KNOWN_HOSTS}" ]; then
		CI_TRIGGER_KNOWN_HOSTS="${target_fields[knownHosts]:-}"
	fi
}

configure_ci_trigger_ssh_opts() {
	local key_file="" known_hosts_file="" scanned_known_hosts="" proxy_script=""
	# Populated through nameref route helpers.
	# shellcheck disable=SC2034
	local safe_node="" proxy_known_hosts_file="" dummy_nix_sshopts="" dummy_bootstrap_nix_sshopts=""
	# Populated through nameref route helpers.
	# shellcheck disable=SC2034
	local -a dummy_bootstrap_opts=()

	CI_TRIGGER_SSH_OPTS=()

	ensure_tmp_dir

	if [ -z "${CI_TRIGGER_SSH_KEY}" ]; then
		if key_file="$(resolve_runtime_key_file "${CI_TRIGGER_KEY_PATH}" 1)" && [ -f "${key_file}" ]; then
			CI_TRIGGER_SSH_KEY="$(<"${key_file}")"
		else
			CI_TRIGGER_SSH_KEY=""
		fi
	fi

	if [ -n "${CI_TRIGGER_SSH_KEY}" ]; then
		key_file="$(tmp_runtime_mktemp ssh "ci-key.XXXXXX")"
		printf '%s\n' "${CI_TRIGGER_SSH_KEY}" >"${key_file}"
		chmod 600 "${key_file}"
		CI_TRIGGER_SSH_OPTS+=(-i "${key_file}" -o IdentitiesOnly=yes)
	fi

	if [ -n "${CI_TRIGGER_KNOWN_HOSTS}" ]; then
		scanned_known_hosts="${CI_TRIGGER_KNOWN_HOSTS}"
	elif [ -n "${CI_TRIGGER_PROXY_CHAIN}" ] || [ -n "${CI_TRIGGER_PROXY_COMMAND}" ]; then
		die "A routed CI controller requires --ci-known-hosts/NIXBOT_CI_KNOWN_HOSTS"
	else
		if [ "${CI_TRIGGER_PORT:-22}" = 22 ]; then
			run_supervised_stdout_capture scanned_known_hosts "" run_quiet_ssh_keyscan -H "${CI_TRIGGER_HOST}" || true
		else
			run_supervised_stdout_capture scanned_known_hosts "" run_quiet_ssh_keyscan -H -p "${CI_TRIGGER_PORT}" "${CI_TRIGGER_HOST}" || true
		fi
		[ -n "${scanned_known_hosts}" ] || die "Could not determine CI host key for ${CI_TRIGGER_HOST}. Pass --ci-known-hosts/NIXBOT_CI_KNOWN_HOSTS or ensure ssh-keyscan can reach the CI host."
	fi

	known_hosts_file="$(tmp_runtime_mktemp ssh "${CI_KNOWN_HOSTS_PREFIX}.XXXXXX")"
	printf '%s\n' "${scanned_known_hosts}" >"${known_hosts_file}"
	chmod 600 "${known_hosts_file}"
	CI_TRIGGER_SSH_OPTS+=(
		-F "${SSH_NULL_CONFIG_FILE}"
		-o "GlobalKnownHostsFile=${SSH_NULL_KNOWN_HOSTS_FILE}"
		-o StrictHostKeyChecking=yes
		-o "UserKnownHostsFile=${known_hosts_file}"
		-o "Port=${CI_TRIGGER_PORT:-22}"
	)

	if [ -n "${CI_TRIGGER_PROXY_COMMAND}" ]; then
		proxy_script="${TMP_SSH_DIR}/proxy-ci-controller-direct.sh"
		write_static_proxy_command_script \
			"${proxy_script}" "${CI_TRIGGER_PROXY_COMMAND}" "${CI_TRIGGER_HOST}" "${CI_TRIGGER_PORT:-22}"
		CI_TRIGGER_SSH_OPTS+=(-o "ProxyCommand=${proxy_script}")
	elif [ -n "${CI_TRIGGER_PROXY_CHAIN}" ]; then
		safe_node="$(tr -c 'a-zA-Z0-9._-' '_' <<<"${CI_TRIGGER_INVENTORY_HOST:-ci-controller}")"
		proxy_known_hosts_file="${TMP_SSH_DIR}/${NODE_KNOWN_HOSTS_PREFIX}.${safe_node}"
		cp "${known_hosts_file}" "${proxy_known_hosts_file}"
		chmod 600 "${proxy_known_hosts_file}"
		apply_proxy_chain_to_ssh_contexts \
			"${CI_TRIGGER_INVENTORY_HOST:-ci-controller}" \
			"${CI_TRIGGER_HOST}" \
			"${CI_TRIGGER_PORT:-22}" \
			"${CI_TRIGGER_PROXY_CHAIN}" \
			CI_TRIGGER_SSH_OPTS \
			dummy_nix_sshopts \
			dummy_bootstrap_opts \
			dummy_bootstrap_nix_sshopts
	fi
}

prepare_ci_trigger_dirty_staged_patch() {
	local trigger_sha="$1" local_repo_root="" local_head="" trigger_commit="" rc=0

	local_repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
	[ -n "${local_repo_root}" ] || die "--dirty-staged --ci-trigger must run from inside a Git checkout"

	local_head="$(git -C "${local_repo_root}" rev-parse --verify HEAD)" ||
		die "Could not resolve local HEAD for --dirty-staged"
	trigger_commit="$(git -C "${local_repo_root}" rev-parse --verify "${trigger_sha}^{commit}" 2>/dev/null)" ||
		die "Requested --dirty-staged trigger SHA is unavailable locally: ${trigger_sha}"

	[ "${trigger_commit}" = "${local_head}" ] ||
		die "--dirty-staged --ci-trigger can only send staged changes based on local HEAD (${local_head}); requested ${trigger_commit}"

	ensure_tmp_dir
	DIRTY_STAGED_PATCH_FILE="$(tmp_runtime_mktemp target "dirty-staged-ci.XXXXXX.patch")"
	DIRTY_STAGED_BASE_SHA="${local_head}"
	warn_if_unstaged_changes_ignored "${local_repo_root}"
	if write_staged_patch_from_repo "${local_repo_root}" "${DIRTY_STAGED_PATCH_FILE}"; then
		return 0
	else
		rc="$?"
	fi
	if [ "${rc}" -eq 2 ]; then
		rm -f "${DIRTY_STAGED_PATCH_FILE}"
		DIRTY_STAGED_PATCH_FILE=""
		DIRTY_STAGED_BASE_SHA=""
		OVERLAY_STAGED=0
		echo "No staged changes to send; continuing CI trigger with committed state" >&2
		return 0
	fi
	return "${rc}"
}

run_ci_trigger() {
	local trigger_sha="${SHA}" trigger_groups="" trigger_hosts="" encoded_request="" config_json="" config_bundle="" patch_bytes=""
	local -a remote_args=()
	if ! is_clean_action && [ -z "${trigger_sha}" ]; then
		trigger_sha="$(git rev-parse --verify HEAD 2>/dev/null || true)"
	fi
	if ! is_clean_action; then
		[ -n "${trigger_sha}" ] || die "Could not resolve local HEAD; pass --sha/NIXBOT_SHA explicitly"
		[[ "${trigger_sha}" =~ ^[0-9a-f]{7,40}$ ]] || die "Unsupported --sha: ${trigger_sha}"
	fi

	action_is_supported "${ACTION}" || die "Unsupported action for --ci-trigger: ${ACTION}"

	config_bundle="$(load_deploy_config_bundle "${NIXBOT_CONFIG_PATH}" "")"
	config_json="$(jq -c '.config' <<<"${config_bundle}")"
	# The caller resolves tracked inventory with its own process-local route to
	# reach the controller. The remote process receives no route or override.
	init_deploy_settings "${config_json}" "${config_bundle}" 1
	if ! is_clean_action; then
		trigger_groups="$(normalize_groups_input "${GROUPS_RAW}")"
		trigger_hosts="$(normalize_hosts_input "${HOSTS_RAW}")"
		[ -n "${trigger_hosts}" ] || die "No valid hosts after normalization"
	fi

	if [ -z "${CI_TRIGGER_HOST}" ]; then
		apply_config_defaults "${config_json}"
	fi
	resolve_ci_trigger_connection
	case "${NIXBOT_ROUTE_REQUEST:-auto}" in
	cf | ts)
		if [ -z "${CI_TRIGGER_INVENTORY_HOST}" ] ||
			! jq -e --arg host "${CI_TRIGGER_INVENTORY_HOST}" \
				'.[$host].routing.effective == true' \
				<<<"${NIXBOT_HOSTS_JSON}" >/dev/null; then
			die "explicit route ${NIXBOT_ROUTE_REQUEST} does not affect the CI controller path"
		fi
		;;
	esac
	if is_clean_action && [ "${OVERLAY_STAGED}" -eq 1 ]; then
		die "--clean --ci-trigger does not accept --dirty-staged"
	fi
	if ! is_clean_action && [ "${OVERLAY_STAGED}" -eq 1 ]; then
		prepare_ci_trigger_dirty_staged_patch "${trigger_sha}"
	fi

	configure_ci_trigger_ssh_opts

	log_section "Phase: Remote Trigger"
	echo "CI host: ${CI_TRIGGER_USER}@${CI_TRIGGER_HOST}" >&2
	[ -z "${CI_TRIGGER_INVENTORY_HOST}" ] || echo "CI inventory host: ${CI_TRIGGER_INVENTORY_HOST}" >&2
	log_routing_context
	echo "Route scope: caller to controller only; not forwarded" >&2
	echo "Action: ${ACTION}" >&2
	if ! is_clean_action; then
		if [ -n "${trigger_groups}" ]; then
			echo "Groups: ${trigger_groups}" >&2
		fi
		if [ "${HOSTS_EXPLICIT}" -eq 1 ] || [ -z "${trigger_groups}" ]; then
			echo "Hosts: ${trigger_hosts}" >&2
		fi
		echo "SHA: ${trigger_sha}" >&2
	fi
	# Intentionally forward only the ci-trigger contract here. The remote side is
	# expected to use its repo-local defaults and checked-in config for
	# deploy-shaping settings such as goal, build host, job counts, rollback
	# policy, and similar local overrides. Operator execution modifiers such as
	# --dry, --force, --dirty, --no-verify, --strategy, and --control-plane-first are explicit parts
	# of this contract.
	if is_clean_action; then
		remote_args=("${ACTION}" --no-override --clean "${NIXBOT_CLEAN_MODE:-auto}")
	else
		remote_args=("${ACTION}" --sha "${trigger_sha}" --no-override)
	fi
	if ! is_clean_action; then
		if [ -n "${trigger_groups}" ]; then
			remote_args+=(--group "${trigger_groups}")
		fi
		if [ "${HOSTS_EXPLICIT}" -eq 1 ] || [ -z "${trigger_groups}" ]; then
			if [ "${HOST_FROM_FLAG}" -eq 1 ]; then
				remote_args+=(--host "${trigger_hosts}")
			else
				remote_args+=(--hosts "${trigger_hosts}")
			fi
		fi
		if [ -n "${REQUIRED_HOSTS_RAW}" ]; then
			remote_args+=(--require-hosts "${REQUIRED_HOSTS_RAW}")
		fi
		if [ -n "${NIXBOT_NIX_CONFIG}" ]; then
			remote_args+=(--nix-config "${NIXBOT_NIX_CONFIG}")
		fi
	fi
	if [ "${BUILD_STRATEGY_EXPLICIT:-0}" -eq 1 ] || [ "${BUILD_STRATEGY_REQUEST:-auto}" != auto ]; then
		echo "Build strategy requested: ${BUILD_STRATEGY_REQUEST} (resolved by controller)" >&2
	fi
	append_build_strategy_args remote_args
	if [ "${LOG_FORMAT}" != "auto" ]; then
		remote_args+=(--log-format "${LOG_FORMAT}")
	elif is_github_actions_log_mode; then
		remote_args+=(--log-format gh)
	fi
	if [ "${DRY_RUN}" -eq 1 ]; then
		remote_args+=(--dry)
		echo "Dry run: true" >&2
	fi
	if [ "${FORCE_REQUESTED}" -eq 1 ]; then
		remote_args+=(--force)
		echo "Force: true" >&2
	fi
	if [ "${RESTART_MANAGED}" -eq 1 ]; then
		remote_args+=(--restart-managed)
		echo "Managed service restart: true" >&2
	fi
	if [ "${CONTROL_PLANE_FIRST}" -eq 1 ]; then
		remote_args+=(--control-plane-first)
		echo "Control-plane host ordering: first" >&2
	fi
	if [ "${VERIFY_AFTER_DEPLOY}" -eq 0 ]; then
		remote_args+=(--no-verify)
		echo "Post-deploy health checks: skipped" >&2
	fi
	if [ "${OVERLAY_STAGED}" -eq 1 ]; then
		remote_args+=(--dirty-staged --dirty-staged-patch-stdin --dirty-staged-base "${DIRTY_STAGED_BASE_SHA}")
		patch_bytes="$(wc -c <"${DIRTY_STAGED_PATCH_FILE}" | tr -d '[:space:]')"
		echo "Dirty staged patch: ${patch_bytes} bytes" >&2
	elif [ "${ALLOW_DIRTY_REPO}" -eq 1 ]; then
		remote_args+=(--dirty)
		echo "Dirty repo allowed: true" >&2
	fi

	encoded_request="$(encode_ssh_command_args "${remote_args[@]}")"
	log_group_end
	if [ -n "${DIRTY_STAGED_PATCH_FILE}" ]; then
		ssh "${CI_TRIGGER_SSH_OPTS[@]}" -- "${CI_TRIGGER_USER}@${CI_TRIGGER_HOST}" \
			"${NIXBOT_SSH_ARGV_PREFIX} ${encoded_request}" <"${DIRTY_STAGED_PATCH_FILE}"
	else
		ssh "${CI_TRIGGER_SSH_OPTS[@]}" -- "${CI_TRIGGER_USER}@${CI_TRIGGER_HOST}" \
			"${NIXBOT_SSH_ARGV_PREFIX} ${encoded_request}"
	fi
}

require_cmds() {
	local missing=0 cmd
	for cmd in "$@"; do
		if ! command -v "${cmd}" >/dev/null 2>&1; then
			echo "Required command not found: ${cmd}" >&2
			missing=1
		fi
	done
	[ "${missing}" -eq 0 ] || exit 1
}

is_deploy_style_action() {
	[ "${HOST_ACTION}" = "deploy" ]
}

is_host_build_only_action() {
	[ "${HOST_ACTION}" = "build" ]
}

is_bootstrap_check_action() {
	[ "${ACTION}" = "check-bootstrap" ]
}

is_clean_action() {
	[ "${ACTION}" = "clean" ]
}

# Resolve the source repo root exactly once. Local clean repo runs reuse the
# current checkout as the mirror; ci/explicit `--repo-path` runs use the
# managed mirror path instead.
resolve_repo_root() {
	local current_repo_root=""

	if [ -n "${NIXBOT_REPO_WORKTREE_ROOT:-}" ]; then
		REPO_WORKTREE_ROOT="${NIXBOT_REPO_WORKTREE_ROOT}"
	fi

	if [ -n "${REPO_WORKTREE_ROOT}" ] || [ "${REPO_PATH_EXPLICIT}" -eq 1 ] || [ -n "${SSH_ORIGINAL_COMMAND:-}" ]; then
		return
	fi

	current_repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
	if [ -n "${current_repo_root}" ]; then
		REPO_ROOT="${current_repo_root}"
		REPO_ROOT_MANAGED=0
	fi
}

# The source mirror is shared across runs, so only fetch/reset/worktree metadata
# updates happen under this short lock. The actual deploy work happens after the
# worktree is created and the lock is released.
acquire_repo_root_lock() {
	local git_dir="" lock_root="" lock_pid="" lock_deadline=0

	[ -n "${REPO_ROOT}" ] || return 0
	if [ -n "${REPO_ROOT_LOCK_DIR}" ] && [ -d "${REPO_ROOT_LOCK_DIR}" ]; then
		return 0
	fi

	git_dir="$(git -C "${REPO_ROOT}" rev-parse --git-common-dir 2>/dev/null || true)"
	if [ -n "${git_dir}" ]; then
		if [[ "${git_dir}" != /* ]]; then
			git_dir="${REPO_ROOT%/}/${git_dir}"
		fi
		lock_root="${git_dir%/}/nixbot-worktree.lock"
	else
		mkdir -p "$(dirname "${REPO_ROOT}")"
		lock_root="${REPO_ROOT%/}.nixbot-worktree.lock"
	fi

	lock_deadline=$((SECONDS + NIXBOT_REPO_ROOT_LOCK_TIMEOUT))
	while ! mkdir "${lock_root}" 2>/dev/null; do
		if [ "${SECONDS}" -ge "${lock_deadline}" ]; then
			lock_pid=""
			if [ -f "${lock_root}/pid" ]; then
				lock_pid="$(<"${lock_root}/pid")"
			fi

			if [ -n "${lock_pid}" ] && kill -0 "${lock_pid}" 2>/dev/null; then
				die "Timed out waiting for repo root lock ${lock_root} held by pid ${lock_pid}"
			fi

			echo "Removing stale repo root lock: ${lock_root}" >&2
			rm -rf "${lock_root}" 2>/dev/null || true
			lock_deadline=$((SECONDS + NIXBOT_REPO_ROOT_LOCK_TIMEOUT))
			continue
		fi

		sleep 0.2
	done

	printf '%s\n' "$$" >"${lock_root}/pid"
	REPO_ROOT_LOCK_DIR="${lock_root}"
}

release_repo_root_lock() {
	if [ -n "${REPO_ROOT_LOCK_DIR}" ] && [ -d "${REPO_ROOT_LOCK_DIR}" ]; then
		rm -rf "${REPO_ROOT_LOCK_DIR}"
	fi
	REPO_ROOT_LOCK_DIR=""
}

ensure_repo_root_exists() {
	local repo_git_ssh_command=""

	mkdir -p "$(dirname "${REPO_ROOT}")"

	if [ -d "${REPO_ROOT}/.git" ] || [ -f "${REPO_ROOT}/.git" ]; then
		return
	fi

	[ -n "${REPO_URL}" ] ||
		die "Managed repo root is missing and no repo URL is configured; set config.repoUrl in ${NIXBOT_CONFIG_PATH} or pass --repo-url"

	if extract_ssh_endpoint_from_repo_url "${REPO_URL}" >/dev/null; then
		repo_git_ssh_command="$(build_repo_git_ssh_command_for_url "${REPO_URL}")" || return 1
		GIT_SSH_COMMAND="${repo_git_ssh_command}" git clone "${REPO_URL}" "${REPO_ROOT}"
	else
		git clone "${REPO_URL}" "${REPO_ROOT}"
	fi
}

reconcile_managed_repo_origin() {
	local origin_url=""

	[ -n "${REPO_URL}" ] || return 0

	origin_url="$(git -C "${REPO_ROOT}" remote get-url origin 2>/dev/null || true)"
	if [ -z "${origin_url}" ]; then
		echo "Adding configured origin to managed repo root" >&2
		git -C "${REPO_ROOT}" remote add origin "${REPO_URL}"
	elif [ "${origin_url}" != "${REPO_URL}" ]; then
		echo "Reconciling managed repo origin with configured repo URL" >&2
		git -C "${REPO_ROOT}" remote set-url origin "${REPO_URL}"
	fi
}

ensure_clean_repo_root() {
	local status_output=""

	if [ "${ALLOW_DIRTY_REPO}" -eq 1 ]; then
		echo "Repo root dirty check bypassed by --dirty" >&2
		return 0
	fi

	status_output="$(git -C "${REPO_ROOT}" status --porcelain=v1 --untracked-files=all 2>/dev/null || true)"
	[ -z "${status_output}" ] || die "Repo root is dirty; nixbot deploys committed state only: ${REPO_ROOT}"
}

fetch_repo_root_origin() {
	local origin_url="" repo_git_ssh_command=""

	origin_url="$(git -C "${REPO_ROOT}" remote get-url origin 2>/dev/null || true)"
	if [ -z "${origin_url}" ]; then
		origin_url="${REPO_URL}"
	fi

	if extract_ssh_endpoint_from_repo_url "${origin_url}" >/dev/null; then
		repo_git_ssh_command="$(build_repo_git_ssh_command_for_url "${origin_url}")" || return 1
		GIT_SSH_COMMAND="${repo_git_ssh_command}" git -C "${REPO_ROOT}" fetch --prune origin
	else
		git -C "${REPO_ROOT}" fetch --prune origin
	fi
}

sync_managed_repo_root() {
	local remote_default_ref=""

	fetch_repo_root_origin

	remote_default_ref="$(git -C "${REPO_ROOT}" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
	if [ -z "${remote_default_ref}" ]; then
		remote_default_ref="origin/master"
	fi

	git -C "${REPO_ROOT}" checkout -B master "${remote_default_ref}" >/dev/null 2>&1

	TF_CHANGE_BASE_REF="$(git -C "${REPO_ROOT}" rev-parse --verify "refs/remotes/${remote_default_ref}" 2>/dev/null || true)"
	if [ -z "${TF_CHANGE_BASE_REF}" ]; then
		TF_CHANGE_BASE_REF="$(git -C "${REPO_ROOT}" rev-parse --verify refs/remotes/origin/master 2>/dev/null || true)"
	fi
}

resolve_repo_worktree_target_ref() {
	if [ -n "${SHA}" ]; then
		printf '%s\n' "${SHA}"
		return 0
	fi

	if [ "${REPO_ROOT_MANAGED}" -eq 1 ]; then
		printf 'master\n'
		return 0
	fi

	git -C "${REPO_ROOT}" rev-parse --verify HEAD
}

# Prepare an isolated execution tree for this run. This is what allows
# concurrent PR dry-runs without mutating the shared source mirror.
prepare_repo_worktree() {
	local target_ref=""

	resolve_repo_root
	[ -n "${REPO_WORKTREE_ROOT}" ] && return 0
	pin_selected_config_override
	ensure_runtime_work_dir
	capture_dirty_staged_patch_stdin
	apply_config_defaults_if_config_available

	acquire_repo_root_lock
	ensure_repo_root_exists
	if [ "${REPO_ROOT_MANAGED}" -eq 1 ]; then
		reconcile_managed_repo_origin
	fi
	ensure_clean_repo_root

	if [ "${REPO_ROOT_MANAGED}" -eq 1 ]; then
		sync_managed_repo_root
	else
		fetch_repo_root_origin >/dev/null 2>&1 || true
		TF_CHANGE_BASE_REF="$(git -C "${REPO_ROOT}" rev-parse --verify refs/remotes/origin/master 2>/dev/null || true)"
	fi

	target_ref="$(resolve_repo_worktree_target_ref)"
	git -C "${REPO_ROOT}" rev-parse --verify "${target_ref}^{commit}" >/dev/null 2>&1 || die "Requested repo target not available: ${target_ref}"
	validate_dirty_staged_base "${target_ref}"

	REPO_WORKTREE_ROOT="${RUNTIME_WORK_DIR}/repo"
	git -C "${REPO_ROOT}" worktree add --detach "${REPO_WORKTREE_ROOT}" "${target_ref}" >/dev/null
	git -C "${REPO_ROOT}" worktree prune >/dev/null 2>&1 || true
	release_repo_root_lock

	overlay_dirty_staged_patch_to_worktree

	[ -f "$(repo_worktree_script_path)" ] || die "deploy script missing in repo worktree: $(repo_worktree_script_path)"
	cd "${REPO_WORKTREE_ROOT}"
}

reexec_repo_script_if_needed() {
	local current_script="" repo_script="" current_resolved="" repo_resolved=""
	local -a reexec_args=("$@")

	[ "${REEXEC_FROM_REPO}" -eq 1 ] || return 0
	[ "${NIXBOT_REEXECED_FROM_REPO:-0}" != "1" ] || return 0

	current_script="${BASH_SOURCE[0]:-$0}"
	repo_script="$(repo_worktree_script_path)"

	[ -f "${repo_script}" ] || die "Repo deploy script missing after checkout: ${repo_script}"

	current_resolved="$(readlink -f "${current_script}" 2>/dev/null || printf '%s\n' "${current_script}")"
	repo_resolved="$(readlink -f "${repo_script}" 2>/dev/null || printf '%s\n' "${repo_script}")"

	if [ "${current_resolved}" = "${repo_resolved}" ]; then
		return 0
	fi

	# Preserve the original argv bytes. Append the frozen overlay decision after
	# the worktree cd so the child cannot discover a different sibling.
	[ "${CONFIG_OVERRIDE_PINNED:-0}" -eq 1 ] ||
		die "Config override selection was not pinned before repo re-exec"
	if [ -n "${CONFIG_OVERRIDE_PINNED_PATH}" ]; then
		reexec_args+=(--config-override "${CONFIG_OVERRIDE_PINNED_PATH}")
	else
		reexec_args+=(--no-override)
	fi

	append_build_strategy_args reexec_args

	log_section "Phase: Repo Re-exec"
	echo "Re-executing deploy from worktree repo script:" >&2
	echo "${repo_script}" >&2
	exec env \
		NIXBOT_REEXECED_FROM_REPO=1 \
		NIXBOT_REPO_ROOT="${REPO_ROOT}" \
		NIXBOT_REPO_WORKTREE_ROOT="${REPO_WORKTREE_ROOT}" \
		NIXBOT_RUNTIME_WORK_DIR="${RUNTIME_WORK_DIR}" \
		NIXBOT_RUNTIME_DIAG_DIR="${NIXBOT_DIAG_DIR}" \
		bash "${repo_script}" "${reexec_args[@]}"
}

##### Config / Secrets #####

resolve_config_path() {
	local path="$1"

	if [[ "${path}" == /* ]]; then
		printf '%s\n' "${path}"
		return
	fi

	if [ -f "${path}" ]; then
		readlink -f "${path}"
		return
	fi

	printf '%s/%s\n' "$(pwd -P)" "${path}"
}

merge_deploy_dependencies_json() {
	local config_json="$1" dependencies_json="$2"

	jq -cn --argjson config "${config_json}" --argjson dependencies "${dependencies_json}" '
    if ($dependencies | type) != "object" then
      error("deploy dependencies output must be an attrset")
    else
      reduce ($dependencies | to_entries[]) as $entry ($config;
        if (.hosts[$entry.key] // null) == null then
          error("deploy dependencies name unknown controller host \($entry.key)")
        elif ($entry.value | type) != "array"
          or any($entry.value[]; (type != "string") or length == 0) then
          error("deploy dependencies for \($entry.key) must be a list of non-empty host names")
        elif any($entry.value[]; ($config.hosts[.] // null) == null) then
          error("deploy dependencies for \($entry.key) name an unknown host")
        else
          .hosts[$entry.key].deps = (((.hosts[$entry.key].deps // []) + $entry.value) | unique)
        end
      )
    end
  '
}

apply_configured_deploy_dependencies_json() {
	local config_json="$1" config_path="$2" key="" dependencies_json="" flake_root=""

	key="$(jq -r --arg default "${NIXBOT_DEFAULT_DEPLOY_DEPS_KEY}" \
		'.config.deployDepsKey // $default' <<<"${config_json}")"
	if [[ ! "${key}" =~ ^[A-Za-z0-9._-]+$ ]]; then
		die "config.deployDepsKey must be a non-empty flake attribute path"
	fi
	flake_root="$(git -C "$(dirname "${config_path}")" rev-parse --show-toplevel 2>/dev/null)" ||
		die "config.deployDepsKey requires the deploy config to belong to a flake worktree"
	run_supervised_stdout_capture \
		dependencies_json \
		"" \
		nix eval --json --no-write-lock-file "${flake_root}#${key}" || return "$?"
	merge_deploy_dependencies_json "${config_json}" "${dependencies_json}"
}

nix_string_literal() {
	local value="$1"

	jq -Rn --arg value "${value}" '$value'
}

deploy_config_function_arguments() {
	local config_path="$1" repository_root="" repository_config="" repository_config_literal=""

	repository_root="$(git -C "$(dirname "${config_path}")" rev-parse --show-toplevel 2>/dev/null || true)"
	repository_config="${repository_root%/}/config"
	if [ -z "${repository_root}" ] || [ ! -f "${repository_config}/default.nix" ]; then
		printf '{}\n'
		return
	fi

	repository_config_literal="$(nix_string_literal "${repository_config}")"
	printf '{ stacks = (import (builtins.toPath %s)).stacks; }\n' "${repository_config_literal}"
}

pin_selected_config_override() {
	local config_path="${NIXBOT_CONFIG_PATH}" resolved_config="" sibling=""

	[ "${CONFIG_OVERRIDE_PINNED:-0}" -eq 0 ] || return 0
	CONFIG_OVERRIDE_PINNED=1
	CONFIG_OVERRIDE_PINNED_PATH=""
	if [ "${SKIP_CONFIG_OVERRIDE:-0}" -eq 1 ]; then
		return 0
	fi
	if [ "${CONFIG_OVERRIDE_EXPLICIT:-0}" -eq 1 ]; then
		CONFIG_OVERRIDE_PINNED_PATH="${NIXBOT_CONFIG_OVERRIDE_PATH}"
		return 0
	fi

	if [[ "${config_path}" == /* ]]; then
		resolved_config="${config_path}"
	elif [ -f "${NIXBOT_INVOCATION_CWD%/}/${config_path}" ]; then
		resolved_config="${NIXBOT_INVOCATION_CWD%/}/${config_path}"
	elif [ -n "${REPO_ROOT:-}" ] && [ -f "${REPO_ROOT%/}/${config_path}" ]; then
		resolved_config="${REPO_ROOT%/}/${config_path}"
	else
		resolved_config="${NIXBOT_INVOCATION_CWD%/}/${config_path}"
	fi
	case "${resolved_config}" in
	*.nix) sibling="${resolved_config%.nix}.override.nix" ;;
	esac
	if [ -n "${sibling}" ] && [ -f "${sibling}" ]; then
		CONFIG_OVERRIDE_PINNED_PATH="$(readlink -f "${sibling}" 2>/dev/null || printf '%s\n' "${sibling}")"
	fi
}

reject_managed_config_override() {
	[ "${NIXBOT_EXECUTOR_KIND:-developer}" = managed ] || return 0
	[ "${CONFIG_OVERRIDE_EXPLICIT:-0}" -eq 0 ] ||
		die "Nixbot config overrides are allowed only for direct developer execution"
	[ "${SKIP_CONFIG_OVERRIDE:-0}" -eq 0 ] || return 0
	pin_selected_config_override
	[ -z "${CONFIG_OVERRIDE_PINNED_PATH:-}" ] ||
		die "Nixbot config overrides are allowed only for direct developer execution"
}

selected_config_override_path() {
	local config_path="$1"

	if [ "${CONFIG_OVERRIDE_PINNED:-0}" -eq 1 ]; then
		[ -z "${CONFIG_OVERRIDE_PINNED_PATH}" ] || printf '%s\n' "${CONFIG_OVERRIDE_PINNED_PATH}"
		return 0
	fi
	if [ "${SKIP_CONFIG_OVERRIDE:-0}" -eq 1 ]; then
		return 0
	fi
	if [ "${CONFIG_OVERRIDE_EXPLICIT:-0}" -eq 1 ]; then
		printf '%s\n' "${NIXBOT_CONFIG_OVERRIDE_PATH}"
		return 0
	fi
	override_config_path_for "${config_path}"
}

load_deploy_config_bundle() {
	local path="$1" override_path=""
	local resolved_path="" resolved_override_path="" function_arguments="" apply_expr="" expr="" output="" base_json="" bundle=""
	local resolved_path_literal="" resolved_override_path_literal="" override_json='{}' override_active=0

	if [ "$#" -ge 2 ]; then
		override_path="$2"
	else
		override_path="$(selected_config_override_path "${path}")"
	fi
	resolved_path="$(resolve_config_path "${path}")"
	[ -f "${resolved_path}" ] || die "Deploy config not found: ${path} (resolved: ${resolved_path})"
	if [ -n "${override_path}" ] &&
		{ [ "${NIXBOT_EXECUTOR_KIND:-developer}" != developer ] || [ "${CI_TRIGGER:-0}" -eq 1 ]; }; then
		die "Nixbot config overrides are allowed only for direct developer execution"
	fi
	if [ -n "${override_path}" ] && [ ! -f "${override_path}" ]; then
		die "Deploy config override not found: ${override_path}"
	fi
	function_arguments="$(deploy_config_function_arguments "${resolved_path}")"
	apply_expr="inventory: if builtins.isFunction inventory then inventory ${function_arguments} else inventory"
	if [ -z "${override_path}" ] || [ ! -f "${override_path}" ]; then
		run_supervised_stdout_capture output "" nix eval --json --file "${resolved_path}" --apply "${apply_expr}" || return "$?"
		base_json="${output}"
		output="$(apply_configured_deploy_dependencies_json "${output}" "${resolved_path}")" || return "$?"
	else
		resolved_override_path="$(resolve_config_path "${override_path}")"
		resolved_path_literal="$(nix_string_literal "${resolved_path}")"
		resolved_override_path_literal="$(nix_string_literal "${resolved_override_path}")"
		# Evaluate base, override and their recursive merge in one Nix process.
		# Nix thunk sharing keeps base/override evaluated once while the returned
		# object preserves layer provenance for the routing ladder.
		expr="
let
	resolveInventory = inventory:
	  if builtins.isFunction inventory
	  then inventory ${function_arguments}
	  else inventory;
	recursiveUpdate = lhs: rhs:
	  lhs
    // rhs
    // builtins.mapAttrs (
      name: rhsValue:
        let
          lhsValue = lhs.\${name} or null;
        in
          if builtins.isAttrs lhsValue && builtins.isAttrs rhsValue
          then recursiveUpdate lhsValue rhsValue
          else rhsValue
    ) rhs;
	base = resolveInventory (import (builtins.toPath ${resolved_path_literal}));
	override = resolveInventory (import (builtins.toPath ${resolved_override_path_literal}));
in
	{
	  config = recursiveUpdate base override;
	  inherit base override;
	}
"
		run_supervised_stdout_capture bundle "" nix eval --impure --json --expr "${expr}" || return "$?"
		base_json="$(jq -c '.base' <<<"${bundle}")" || return "$?"
		override_json="$(jq -c '.override' <<<"${bundle}")" || return "$?"
		output="$(jq -c '.config' <<<"${bundle}")" || return "$?"
		output="$(apply_configured_deploy_dependencies_json "${output}" "${resolved_path}")" || return "$?"
		override_active=1
	fi

	# Operator overlays are developer-local. Managed and CI processes must use
	# tracked inventory only, including config-only actions.
	if [ "${override_active}" -eq 1 ] &&
		{ [ "${NIXBOT_EXECUTOR_KIND:-developer}" != developer ] || [ "${CI_TRIGGER:-0}" -eq 1 ]; }; then
		die "Nixbot config overrides are allowed only for direct developer execution"
	fi
	normalize_deploy_hosts \
		"${base_json}" "${base_json}" '{}' 0 \
		default validation "" default >/dev/null || return 1
	normalize_deploy_hosts \
		"${output}" "${base_json}" "${override_json}" "${override_active}" \
		default validation "" default >/dev/null || return 1

	# Return the merged config and the operator layer together so callers never
	# need process-wide override state. --no-override only clears the file path.
	jq -cn \
		--argjson config "${output}" \
		--argjson base "${base_json}" \
		--argjson override "${override_json}" \
		--argjson overrideActive "${override_active}" \
		'{config:$config, base:$base, override:$override, overrideActive:$overrideActive}'
}

load_deploy_config_json() {
	load_deploy_config_bundle "$@" | jq -c '.config'
}

apply_config_defaults_if_config_available() {
	local config_path="" config_json=""

	if [ -f "$(resolve_config_path "${NIXBOT_CONFIG_PATH}")" ]; then
		config_path="${NIXBOT_CONFIG_PATH}"
	elif [ -n "${REPO_ROOT:-}" ] && [ -f "${REPO_ROOT%/}/${NIXBOT_CONFIG_PATH}" ]; then
		config_path="${REPO_ROOT%/}/${NIXBOT_CONFIG_PATH}"
	else
		return 0
	fi

	config_json="$(load_deploy_config_json "${config_path}")" || return "$?"
	apply_config_defaults "${config_json}"
}

derive_groups_json() {
	local config_json="$1"

	jq -c '
    def stable_unique:
      reduce .[] as $item ([]; if index($item) then . else . + [$item] end);
    .hosts // {}
    | if type == "object" then . else error("hosts must be an attrset") end
    | to_entries
    | reduce .[] as $host ({};
        (
          ($host.value.groups // [])
          | if type == "array" then .
            else error("host groups must be lists")
            end
          | map(
              if type == "string" and length > 0 then .
              else error("host groups must contain non-empty strings")
              end
            )
          | map(select(startswith("-") | not))
        ) as $groups
        | reduce $groups[] as $group (.;
            .[$group] = ((.[$group] // []) + [$host.key])
          )
      )
    | with_entries(.value |= stable_unique)
  ' <<<"${config_json}"
}

derive_group_dependency_exclusions_json() {
	local config_json="$1"

	jq -c '
    def stable_unique:
      reduce .[] as $item ([]; if index($item) then . else . + [$item] end);
    .hosts // {}
    | if type == "object" then . else error("hosts must be an attrset") end
    | to_entries
    | reduce .[] as $host ({};
        (
          ($host.value.groups // [])
          | if type == "array" then .
            else error("host groups must be lists")
            end
          | map(
              if type == "string" and length > 0 then .
              else error("host groups must contain non-empty strings")
              end
            )
          | map(select(startswith("-")) | .[1:])
          | map(
              if length > 0 then .
              else error("negated host groups must include a group name")
              end
            )
        ) as $groups
        | reduce $groups[] as $group (.;
            .[$group] = ((.[$group] // []) + [$host.key])
          )
      )
    | with_entries(.value |= stable_unique)
  ' <<<"${config_json}"
}

validate_host_health_check_config() {
	local config_json="$1"

	jq -e '
    all((.hosts // {})[];
      if has("healthCheck") then
        (.healthCheck | type == "object")
        and (.healthCheck as $health
          | (($health | keys - ["ignore"] | length) == 0)
          and (if $health | has("ignore") then
              $health.ignore as $units
              | ($units | type == "array")
              and all($units[];
                type == "string"
                and length > 0
                and (test("[[:space:]]") | not))
              and (($units | unique | length) == ($units | length))
            else true
            end))
      else true
      end)
  ' <<<"${config_json}" >/dev/null ||
		die "Nixbot hosts[].healthCheck.ignore must be a unique list of non-empty unit names without whitespace"
}

resolve_tracked_self_host() {
	local base_json="$1" aliases_json="" matches_json="" count=0

	aliases_json="$(bash_args_to_json_array "${CURRENT_HOST_IDENTITY_ALIASES[@]}")"
	matches_json="$(jq -c --argjson aliases "${aliases_json}" '
    def alias_matches($value):
      ($aliases | index($value)) != null;
    def resource_id($entry):
      if ($entry.value | has("resourceId")) and $entry.value.resourceId != null then
        if ($entry.value.resourceId | type) == "string" and ($entry.value.resourceId | length) > 0
        then $entry.value.resourceId
        else error("tracked host \($entry.key) resourceId must be a non-empty string")
        end
      else $entry.key
      end;
    if type != "object" then
      error("tracked inventory must be an attrset")
    elif has("hosts") and .hosts != null and (.hosts | type) != "object" then
      error("tracked inventory hosts must be an attrset")
    else
      ((.hosts // {}) | to_entries | map(
        if (.value | type) != "object"
        then error("tracked host \(.key) must be an attrset")
        else .
        end
      )) as $entries
      | ([$entries[] | select(alias_matches(.key)) | .key] | unique) as $keys
      | if ($keys | length) > 0 then $keys
        else ([$entries[] | (resource_id(.) as $resource | select(alias_matches($resource)) | .key)] | unique)
        end
    end
  ' <<<"${base_json}")" || return 1
	count="$(jq 'length' <<<"${matches_json}")"
	case "${count}" in
	0)
		return 0
		;;
	1)
		jq -r '.[0]' <<<"${matches_json}"
		;;
	*)
		die "Managed nixbot executor identity is ambiguous: $(jq -r 'join(", ")' <<<"${matches_json}"); pass an explicit --route to bypass auto"
		;;
	esac
}

resolve_route_state() {
	local base_json="$1" override_json="${2:-{\}}" override_active="${3:-0}"
	local requested="${NIXBOT_ROUTE_REQUEST:-auto}" active="" source="" self_host=""
	local override_route="absent"

	override_route="$(jq -r '
    (.config // {}) as $config
    | if ($config | type) != "object" then
        error("override config must be an attrset")
      elif ($config | has("route")) then
        if ($config.route | type) != "string"
          or (["auto", "default", "cf", "ts"] | index($config.route)) == null
        then error("override config.route must be auto, default, cf, or ts")
        else $config.route
        end
      else "absent"
      end
  ' <<<"${override_json}")" || return 1

	case "${requested}" in
	default | cf | ts)
		active="${requested}"
		if [ "${NIXBOT_ROUTE_EXPLICIT:-0}" -eq 1 ]; then
			source="${NIXBOT_ROUTE_SOURCE_HINT:-cli}"
		else
			source="env"
		fi
		;;
	auto)
		if [ "${override_active}" -eq 1 ] && [ "${override_route}" != absent ]; then
			if [ "${NIXBOT_EXECUTOR_KIND:-developer}" != developer ] || [ "${CI_TRIGGER:-0}" -eq 1 ]; then
				die "override config.route is allowed only for direct developer execution"
			fi
			if [ "${override_route}" != auto ]; then
				active="${override_route}"
				source="override"
			fi
		fi
		if [ -z "${active}" ]; then
			if [ "${NIXBOT_EXECUTOR_KIND:-developer}" = managed ]; then
				self_host="$(resolve_tracked_self_host "${base_json}")" || return 1
				[ -n "${self_host}" ] ||
					die "Managed nixbot executor does not match any tracked host by exact host/resource identity; pass an explicit --route to bypass auto"
				active="default"
				source="managed-self"
			else
				# Developer hostnames are not routing authority: an unrelated
				# workstation may legitimately share a short name with inventory.
				active="cf"
				source="developer"
			fi
		fi
		;;
	*)
		die "Unsupported route request: ${requested} (expected auto|default|cf|ts)"
		;;
	esac

	printf '%s\t%s\t%s\t%s\n' "${active}" "${source}" "${requested}" "${self_host}"
}

normalize_deploy_hosts() {
	local config_json="$1" base_json="$2" override_json="${3:-{\}}" override_active="${4:-0}"
	local active_route="$5" source="$6" self_host="$7" requested_route="$8"

	if [ "${override_active}" -eq 1 ] && [ "${NIXBOT_EXECUTOR_KIND:-developer}" != developer ]; then
		die "Nixbot config overrides are allowed only for direct developer execution"
	fi

	jq -ecn \
		--argjson config "${config_json}" \
		--argjson base "${base_json}" \
		--argjson override "${override_json}" \
		--argjson overrideActive "${override_active}" \
		--arg active "${active_route}" \
		--arg source "${source}" \
		--arg self "${self_host}" \
		--arg requested "${requested_route}" '
    def inventory_hosts($inventory; $label):
      if ($inventory | type) != "object" then
        error("\($label) inventory must be an attrset")
      elif ($inventory | has("hosts")) and ($inventory.hosts | type) != "object"
      then error("\($label) hosts must be an attrset")
      else ($inventory.hosts // {})
      end;
    def inventory_config($inventory; $label):
      if ($inventory | type) != "object" then
        error("\($label) inventory must be an attrset")
      elif ($inventory | has("config")) and ($inventory.config | type) != "object"
      then error("\($label) config must be an attrset")
      else ($inventory.config // {})
      end;
    def normalized_port($value; $label):
      if $value == null then null
      elif ($value | type) == "number"
        and ($value | floor) == $value and $value >= 1 and $value <= 65535
      then ($value | tostring)
      elif ($value | type) == "string"
        and ($value | test("^[0-9]+$"))
        and ($value | tonumber) >= 1 and ($value | tonumber) <= 65535
      then (($value | tonumber) | tostring)
      else error("\($label) must be an integer from 1 to 65535")
      end;
    def optional_string($route; $key; $label):
      if ($route | has($key)) and $route[$key] != null then
        if ($route[$key] | type) != "string" or ($route[$key] | length) == 0
        then error("\($label).\($key) must be a non-empty string")
        else $route[$key]
        end
      else null
      end;
    def decode_route($route; $label; $fallbackTarget; $targetRequired):
      if ($route | type) == "string" then
        if ($route | length) == 0
        then error("\($label) must be a non-empty string")
        else {target: $route}
        end
      elif ($route | type) != "object" then
        error("\($label) must be a string or attrset")
      elif (($route | keys) - ["target", "port", "proxyJump", "proxyCommand"] | length) != 0 then
        error("\($label) supports only target, port, proxyJump, and proxyCommand")
      else
        (if ($route | has("target")) and $route.target != null then
           if ($route.target | type) != "string" or ($route.target | length) == 0
           then error("\($label).target must be a non-empty string")
           else $route.target
           end
         elif $targetRequired then
           error("\($label).target is required and must be a non-empty string")
         else $fallbackTarget
         end) as $target
        | (normalized_port(
            if ($route | has("port")) then $route.port else null end;
            "\($label).port"
          )) as $port
        | (optional_string($route; "proxyJump"; $label)) as $jump
        | (optional_string($route; "proxyCommand"; $label)) as $command
        | if $jump != null and $command != null then
            error("\($label) cannot define both proxyJump and proxyCommand")
          else
            {target: $target}
            + (if $port == null then {} else {port: $port} end)
            + (if $jump == null then {} else {proxyJump: $jump} end)
            + (if $command == null then {} else {proxyCommand: $command} end)
          end
      end;
    def default_route($name; $host; $label):
      reduce ["target", "port", "proxyJump", "proxyCommand"][] as $key
        ({};
          if ($host | has($key)) then .[$key] = $host[$key] else . end
        )
      | decode_route(.; "\($label) host \($name) default route"; $name; false);
    def named_routes($name; $host; $label):
      if ($host | has("routes") | not) then {}
      elif $host.routes == null or ($host.routes | type) != "object" then
        error("\($label) host \($name).routes must be an attrset")
      elif ($host.routes | has("default")) then
        error("\($label) host \($name) must use top-level transport keys for the implicit default route")
      elif (($host.routes | keys) - ["cf", "ts"] | length) != 0 then
        error("\($label) host \($name).routes supports only cf and ts")
      else
        $host.routes
        | with_entries(
            .value = decode_route(
              .value;
              "\($label) host \($name) routes.\(.key)";
              "";
              true
            )
          )
      end;
    def validate_host($name; $host; $label):
      if ($host | type) != "object" then
        error("\($label) host \($name) must be an attrset")
      elif ($host | has("route")) or ($host | has("routing")) then
        error("\($label) host \($name) already contains normalized routing state")
      elif ($host | has("nixbotConfig")) and $host.nixbotConfig != null
        and ($host.nixbotConfig | type) != "object"
      then error("\($label) host \($name).nixbotConfig must be an attrset")
      elif (($host.nixbotConfig // {}) | has("route")) then
        error("\($label) host \($name).nixbotConfig.route is unsupported; route selection is process-local")
      elif ($host | has("resourceId")) and $host.resourceId != null
        and (($host.resourceId | type) != "string" or ($host.resourceId | length) == 0)
      then error("\($label) host \($name).resourceId must be a non-empty string")
      elif ($host | has("groups"))
        and (($host.groups | type) != "array"
          or any($host.groups[]; (type != "string") or length == 0))
      then error("\($label) host \($name).groups must be a list of non-empty strings")
      else
        default_route($name; $host; $label)
        | named_routes($name; $host; $label)
        | true
      end;
    def replace_override_routes($merged; $overlay):
      reduce ((($overlay.hosts // {}) | to_entries[])) as $host
        ($merged;
          if ($host.value | type) == "object"
            and ($host.value.routes? | type) == "object"
          then reduce ($host.value.routes | to_entries[]) as $route
            (.; .hosts[$host.key].routes[$route.key] = $route.value)
          else .
          end
        );
    def validate_layer($inventory; $label):
      (inventory_config($inventory; $label)) as $layerConfig
      | if ($layerConfig | has("hostDefaults"))
          and ($layerConfig.hostDefaults | type) != "object"
        then error("\($label) config.hostDefaults must be an attrset")
        else . end
      | (inventory_hosts($inventory; $label)) as $hosts
      | reduce ($hosts | to_entries[]) as $entry
          (true; validate_host($entry.key; $entry.value; $label));
    def selected_route($hosts; $name; $route):
      ($hosts[$name].routes) as $routes
      | if $route != "default" and ($routes | has($route))
        then {name: $route, route: $routes[$route]}
        else {name: "default", route: $routes.default}
        end;
    def validate_path($hosts; $name; $route; $seen):
      if ($seen | index($name)) != null then
        error("route \($route) proxyJump cycle: \($seen + [$name] | join(" -> "))")
      elif ($hosts | has($name) | not) then
        error("route \($route) names unknown host \($name)")
      else
        (selected_route($hosts; $name; $route)) as $selected
        | ($selected.route.proxyJump // "") as $jump
        | if $jump == "" then true
          elif ($hosts | has($jump) | not) then
            error("host \($name) route \($selected.name) proxyJump names unknown host \($jump)")
          else validate_path($hosts; $jump; $route; $seen + [$name])
          end
      end;
    def first_route_hop($hosts; $name; $route; $seen):
      if $route == "default"
        or ($seen | index($name)) != null
        or ($hosts | has($name) | not)
      then null
      else
        (selected_route($hosts; $name; $route)) as $selected
        | if $selected.name == $route then $name
          else
            ($selected.route.proxyJump // "") as $jump
            | if $jump == "" then null
              else first_route_hop($hosts; $jump; $route; $seen + [$name])
              end
          end
      end;
    def route_hops($hosts; $name; $route; $seen):
      if ($seen | index($name)) != null or ($hosts | has($name) | not) then []
      else
        (selected_route($hosts; $name; $route)) as $selected
        | ($selected.route.proxyJump // "") as $jump
        | if $jump == "" then []
          else
            (selected_route($hosts; $jump; $route)) as $next
            | ([{
                host: $jump,
                selected: $next.name,
                target: $next.route.target,
                proxyCommand: ($next.route.proxyCommand != null)
              }
              + (if $next.route.port == null
                 then {} else {port: ($next.route.port | tonumber)} end)]
              + route_hops($hosts; $jump; $route; $seen + [$name]))
          end
      end;

    (inventory_config($base; "tracked")) as $baseConfig
    | (inventory_config($override; "override")) as $overrideConfig
    | if ($baseConfig | has("route")) then
        error("tracked config.route is forbidden; put config.route in the local override")
      elif ($overrideConfig | has("route"))
        and (
          ($overrideConfig.route | type) != "string"
          or (["auto", "default", "cf", "ts"] | index($overrideConfig.route)) == null
        )
      then error("override config.route must be auto, default, cf, or ts")
      else . end
    | validate_layer($base; "tracked")
    | validate_layer($override; "override")
    | (replace_override_routes(
        $config;
        if $overrideActive == 1 then $override else {} end
      )) as $effectiveConfig
    | validate_layer($effectiveConfig; "merged")
    | (inventory_hosts($effectiveConfig; "merged")) as $mergedHosts
    | reduce ($mergedHosts | to_entries[]) as $entry
        ({};
          $entry.key as $name
          | $entry.value as $mergedHost
          | (default_route($name; $mergedHost; "merged")) as $default
          | (named_routes($name; $mergedHost; "merged")) as $named
          | .[$name] = {
              meta: ($mergedHost
                | del(.target, .port, .proxyJump, .proxyCommand, .routes, .routing)),
              routes: ({default: $default} + $named)
            }
        ) as $hosts
    | reduce ($hosts | keys[]) as $name
        (true;
          reduce ["default", "cf", "ts"][] as $route
            (.; validate_path($hosts; $name; $route; []))
        )
    | $hosts
    | with_entries(
        .key as $name
        | (selected_route($hosts; $name; $active)) as $selected
        | (first_route_hop($hosts; $name; $active; [])) as $routeHop
        | (route_hops($hosts; $name; $active; [])) as $hops
        | .value = (
            .value.meta
            + $selected.route
            + {
                routing: (
                  {
                    requested: $requested,
                    active: $active,
                    selected: $selected.name,
                    source: $source,
                    fallback: ($selected.name != $active),
                    effective: ($active == "default" or $routeHop != null),
                    proxyCommand: ($selected.route.proxyCommand != null)
                  }
                  + (if $self == "" then {} else {self: $self} end)
                  + (if $routeHop == null then {} else {routeHop: $routeHop} end)
                  + (if ($hops | length) == 0 then {} else {hops: $hops} end)
                )
              }
          )
      )
    | if ($requested == "cf" or $requested == "ts")
        and all(.[]; .routing.effective != true)
      then error("explicit route \($requested) does not affect any host path")
      else .
      end
  '
}

configure_deploy_hosts() {
	local config_json="$1" base_json="${2:-}" override_json="${3:-{\}}" override_active="${4:-0}"
	local route_state="" active="" source="" self_host="" requested=""

	[ -n "${base_json}" ] || die "configure_deploy_hosts requires the tracked base layer"
	if [ "${override_active}" -eq 1 ] && [ "${NIXBOT_EXECUTOR_KIND:-developer}" != developer ]; then
		die "Nixbot config overrides are allowed only for direct developer execution"
	fi
	# An operator route replacement must not hide a broken tracked route graph.
	normalize_deploy_hosts \
		"${base_json}" "${base_json}" '{}' 0 \
		default validation "" default >/dev/null || return 1
	route_state="$(resolve_route_state "${base_json}" "${override_json}" "${override_active}")" || return 1
	IFS=$'\t' read -r active source requested self_host <<<"${route_state}"
	normalize_deploy_hosts \
		"${config_json}" "${base_json}" "${override_json}" "${override_active}" \
		"${active}" "${source}" "${self_host}" "${requested}"
}

routing_provenance() {
	local source="$1" self="$2"

	case "${source}" in
	override) printf 'override\n' ;;
	cli) printf '%s\n' '--route' ;;
	env) printf 'NIXBOT_ROUTE\n' ;;
	managed-self) printf 'managed self=%s\n' "${self}" ;;
	developer) printf 'developer\n' ;;
	*) printf '%s\n' "${source}" ;;
	esac
}

host_routing_line() {
	local node="$1" hosts_json="${NIXBOT_HOSTS_JSON:-}"
	local target="" proxy_command="" active="" selected="" source="" self=""
	local fallback=false route_hop="" suffix="" via="" provenance=""
	local fields=""

	[ -n "${hosts_json}" ] || return 0
	fields="$(jq -r --arg host "${node}" '
    (.[$host] // {}) as $cfg
    | ($cfg.routing // null) as $routing
    | if $routing == null then empty
      else
        [($cfg.target // $host), ($cfg.proxyCommand // ""), ($routing.active // ""),
         ($routing.selected // ""), ($routing.source // ""), ($routing.self // ""),
         (($routing.fallback // false) | tostring), ($routing.routeHop // "")]
        | join("\u001f")
      end
  ' <<<"${hosts_json}")" || die "Nixbot host routing state is invalid"
	[ -n "${fields}" ] || return 0
	IFS=$'\x1f' read -r target proxy_command active selected source self fallback route_hop <<<"${fields}" || return 0
	[ -n "${active}" ] || return 0

	if [[ "${proxy_command}" == *cloudflared* ]] || jq -e --arg host "${node}" '
      def uses_cloudflared($name; $seen):
        if ($seen | index($name)) != null or (has($name) | not) then false
        else
          .[$name] as $cfg
          | (($cfg.proxyCommand // "") | contains("cloudflared"))
            or (if ($cfg.proxyJump // "") == "" then false
                else uses_cloudflared($cfg.proxyJump; $seen + [$name])
                end)
        end;
      uses_cloudflared($host; [])
    ' <<<"${hosts_json}" >/dev/null; then
		suffix=" + cloudflared"
	fi
	if [ -n "${route_hop}" ] && [ "${route_hop}" != "${node}" ] && [ "${active}" != default ]; then
		via=" through ${route_hop}"
	fi
	provenance="$(routing_provenance "${source}" "${self}")"
	if [ "${fallback}" = true ]; then
		provenance="fallback to ${selected}; ${provenance}"
	fi

	printf '  routing: %s via %s%s%s (%s)\n' \
		"${active}" "${target}" "${via}" "${suffix}" "${provenance}"
}

host_routing_failure_hint() {
	local node="$1" hosts_json="${NIXBOT_HOSTS_JSON:-}" routing=""
	local active="" effective=false

	routing="$(host_routing_line "${node}")"
	[ -n "${routing}" ] || return 0
	if [ -n "${hosts_json}" ]; then
		read -r active effective < <(jq -r --arg host "${node}" \
			'.[$host].routing | "\(.active // "") \(.effective // false)"' <<<"${hosts_json}")
	fi
	printf 'cannot reach %s; %s\n' "${node}" "${routing#  routing: }" >&2
	[ "${active}" != default ] || return 0
	if [ "${effective}" != true ]; then
		printf 'route %s is unavailable in this host path\n' "${active}" >&2
	elif [ "${SKIP_CONFIG_OVERRIDE:-0}" -eq 0 ] &&
		[ "${NIXBOT_EXECUTOR_KIND:-developer}" = developer ] &&
		[ "${CI_TRIGGER:-0}" -eq 0 ]; then
		printf 'try --route=default, or set config.route = "default" in your nixbot override\n' >&2
	else
		printf 'try --route=default\n' >&2
	fi
}

init_deploy_settings() {
	local config_json="$1" config_bundle="${2:-}" resolve_routing="${3:-1}"
	local base_json="" override_json='{}' override_active=0 resolved_config_path=""
	local route_state="" requested_route="" defaults_json=""
	local -A defaults=()

	if [ -n "${config_bundle}" ]; then
		config_json="$(jq -c '.config' <<<"${config_bundle}")" || die "Nixbot config bundle is invalid"
		base_json="$(jq -c '.base' <<<"${config_bundle}")" || die "Nixbot config bundle base is invalid"
		[ -n "${base_json}" ] && [ "${base_json}" != null ] || die "Nixbot config bundle is missing the tracked base layer"
		override_json="$(jq -c '.override // {}' <<<"${config_bundle}")" || die "Nixbot config bundle override is invalid"
		override_active="$(jq -r '.overrideActive // 0' <<<"${config_bundle}")" || die "Nixbot config bundle override state is invalid"
	fi

	validate_host_health_check_config "${config_json}"
	if [ "${resolve_routing}" -eq 1 ] && [ -z "${config_bundle}" ]; then
		die "Nixbot host routing requires the tracked config bundle from load_deploy_config_bundle"
	fi

	resolved_config_path="$(resolve_config_path "${NIXBOT_CONFIG_PATH}")"
	NIXBOT_CONFIG_DIR="$(cd "$(dirname "${resolved_config_path}")" && pwd -P)"

	defaults_json="$(jq -c '
    .config.hostDefaults // {}
    | {user, key, knownHosts, bootstrapKey, operatorUser, operatorKey, ageIdentityKey}
  ' <<<"${config_json}")" || return 1
	json_object_to_bash_map "${defaults_json}" defaults || return 1
	NIXBOT_DEFAULT_USER="${defaults[user]:-root}"
	NIXBOT_DEFAULT_KEY_PATH="${defaults[key]:-}"
	NIXBOT_DEFAULT_KNOWN_HOSTS="${defaults[knownHosts]:-}"
	NIXBOT_DEFAULT_BOOTSTRAP_KEY="${defaults[bootstrapKey]:-${NIXBOT_DEFAULT_KEY_PATH}}"
	NIXBOT_DEFAULT_BOOTSTRAP_USER="${defaults[operatorUser]:-}"
	NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH="${defaults[operatorKey]:-}"
	NIXBOT_DEFAULT_AGE_IDENTITY_KEY="${defaults[ageIdentityKey]:-}"
	if [ "${resolve_routing}" -eq 1 ]; then
		# Normalization runs in command substitution, so capture the process-wide
		# route decision here before rewriting each host transport.
		route_state="$(resolve_route_state "${base_json}" "${override_json}" "${override_active}")" ||
			exit $?
		IFS=$'\t' read -r NIXBOT_ROUTE_ACTIVE NIXBOT_ROUTE_SOURCE requested_route NIXBOT_ROUTE_SELF <<<"${route_state}"
		NIXBOT_HOSTS_JSON="$(normalize_deploy_hosts \
			"${config_json}" "${base_json}" "${override_json}" "${override_active}" \
			"${NIXBOT_ROUTE_ACTIVE}" "${NIXBOT_ROUTE_SOURCE}" "${NIXBOT_ROUTE_SELF}" "${requested_route}")" ||
			exit $?
	else
		NIXBOT_ROUTE_ACTIVE=""
		NIXBOT_ROUTE_SOURCE=""
		NIXBOT_ROUTE_SELF=""
		NIXBOT_HOSTS_JSON="$(jq -c '.hosts // {}' <<<"${config_json}")" || die "Nixbot host map is invalid"
	fi
	NIXBOT_GROUPS_JSON="$(derive_groups_json "${config_json}")" || die "Nixbot host groups must be lists of non-empty strings"
	NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON="$(derive_group_dependency_exclusions_json "${config_json}")" || die "Nixbot host groups must be lists of non-empty strings"
	apply_config_defaults "${config_json}"

	if [ -n "${NIXBOT_USER_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_USER="${NIXBOT_USER_OVERRIDE}"
	fi

	if [ -n "${NIXBOT_KEY_PATH_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_KEY_PATH="${NIXBOT_KEY_PATH_OVERRIDE}"
	elif [ -n "${NIXBOT_USER_OVERRIDE}" ]; then
		# If user override is set but key override is not, avoid forcing default key.
		NIXBOT_DEFAULT_KEY_PATH=""
	fi

	if [ -n "${NIXBOT_OPERATOR_USER_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_BOOTSTRAP_USER="${NIXBOT_OPERATOR_USER_OVERRIDE}"
	fi

	if [ -n "${NIXBOT_OPERATOR_KEY_PATH_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH="${NIXBOT_OPERATOR_KEY_PATH_OVERRIDE}"
	elif [ -n "${NIXBOT_OPERATOR_USER_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH=""
	fi

	if [ -n "${NIXBOT_BOOTSTRAP_KEY_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_BOOTSTRAP_KEY="${NIXBOT_BOOTSTRAP_KEY_OVERRIDE}"
	fi

	if [ -n "${NIXBOT_KNOWN_HOSTS_OVERRIDE}" ]; then
		NIXBOT_DEFAULT_KNOWN_HOSTS="${NIXBOT_KNOWN_HOSTS_OVERRIDE}"
	fi
}

apply_config_defaults() {
	local config_json="$1" nixbot_config_json="" configured_default_group="" configured_default_hosts="" configured_controller="" configured_builder="" configured_cache_host="" configured_cache_url="" configured_repo_url="" configured_deploy_jobs_per_domain=""

	nixbot_config_json="$(jq -c '.config // {}' <<<"${config_json}")"
	jq -e '
      . as $inventory
      | (.config // {}) as $config
      | def nonempty: type == "string" and length > 0;
      def known_host($name):
        ([($inventory.hosts // {})
          | to_entries[]
          | select(.value.resourceId? == $name)
          | .key] | unique) as $resources
        | if (($inventory.hosts // {}) | has($name)) then true
          elif ($resources | length) > 0 then ($resources | length) == 1
          else false
          end;
      if ($config | has("controller") or has("transferBroker") or has("builders") or has("registries")) then
        ($config.controller | nonempty)
        and ($config.transferBroker | nonempty)
        and ($config.builders | type == "array" and length > 0)
        and (all($config.builders[]; nonempty))
        and (($config.builders | unique | length) == ($config.builders | length))
        and ($config.registries | type == "object")
        and ($config.registries.nix | type == "object")
        and (all($config.registries[]; type == "object" and (.host | nonempty) and (.url | nonempty)))
        and known_host($config.controller)
        and known_host($config.transferBroker)
        and all($config.builders[]; known_host(.))
        and all($config.registries[].host; known_host(.))
      else true
      end
    ' <<<"${config_json}" >/dev/null ||
		die "Nixbot capability config requires known controller/transferBroker hosts, unique known builders, and registries with known host and non-empty url"
	if [ "${NIXBOT_JOBS_PER_DOMAIN_EXPLICIT}" -eq 0 ]; then
		configured_deploy_jobs_per_domain="$(
			jq -r '
        .deployJobsPerDomain // ""
        | if . == "" then ""
          elif type == "number" and . > 0 and floor == . then tostring
          else error("deployJobsPerDomain must be a positive integer")
          end
      ' <<<"${nixbot_config_json}"
		)" || die "Nixbot deployJobsPerDomain must be a positive integer"
		if [ -n "${configured_deploy_jobs_per_domain}" ]; then
			NIXBOT_PARALLEL_JOBS_PER_DOMAIN="${configured_deploy_jobs_per_domain}"
		fi
	fi

	if [ "${HOSTS_EXPLICIT}" -eq 0 ]; then
		configured_default_hosts="$(
			jq -r '
        .defaultHosts // "all"
        | if type == "string" and length > 0 then .
          else error("defaultHosts must be a non-empty string")
          end
      ' <<<"${nixbot_config_json}"
		)" || die "Nixbot defaultHosts must be a non-empty string"
		HOSTS_RAW="${configured_default_hosts}"
	fi
	if [ -z "${GROUPS_RAW}" ] && [ "${HOSTS_EXPLICIT}" -eq 0 ]; then
		configured_default_group="$(
			jq -r '
        .defaultGroup // ""
        | if type == "string" then .
          else error("defaultGroup must be a string")
          end
      ' <<<"${nixbot_config_json}"
		)" || die "Nixbot defaultGroup must be a string"
		if [ -n "${configured_default_group}" ]; then
			GROUPS_RAW="${configured_default_group}"
		fi
	fi
	NIXBOT_CONTROLLER_HOST_ROLE="$(jq -r '.controller // .ci.host // empty' <<<"${nixbot_config_json}")"
	NIXBOT_REGISTRY_HOST_ROLES_JSON="$(jq -c '
    [
      ((.registries // {}) | to_entries | sort_by(.key)[] | .value.host),
      (if has("registries") then empty else (.buildCache.host // empty) end)
    ]
    | map(select(type == "string" and length > 0))
  ' <<<"${nixbot_config_json}")"
	NIXBOT_CONTROL_PLANE_HOSTS_JSON="$(resolve_control_plane_hosts_json)" ||
		die "Cannot resolve controller and registry capabilities to inventory hosts"

	if [ -z "${CI_TRIGGER_HOST}" ]; then
		configured_controller="${NIXBOT_CONTROLLER_HOST_ROLE}"
		CI_TRIGGER_HOST="${configured_controller}"
	fi

	if [ "${BUILD_HOST_EXPLICIT}" -eq 0 ]; then
		configured_builder="$(jq -r '.builders[0] // empty' <<<"${nixbot_config_json}")"
		if [ -n "${configured_builder}" ]; then
			BUILD_HOST="${configured_builder}"
		fi
	fi

	if [ -z "${BUILD_CACHE_URL}" ]; then
		configured_cache_url="$(jq -r '.registries.nix.url // .buildCache.url // empty' <<<"${nixbot_config_json}")"
		BUILD_CACHE_URL="${configured_cache_url}"
	fi

	if [ -z "${BUILD_CACHE_HOST}" ]; then
		configured_cache_host="$(jq -r '.registries.nix.host // .buildCache.host // empty' <<<"${nixbot_config_json}")"
		BUILD_CACHE_HOST="${configured_cache_host}"
	fi

	if [ -z "${REPO_URL}" ]; then
		configured_repo_url="$(jq -r '.repoUrl // empty' <<<"${nixbot_config_json}")"
		REPO_URL="${configured_repo_url}"
	fi
}

resolve_key_source_path() {
	local key_path="$1"

	if [ -z "${key_path}" ]; then
		printf '\n'
		return
	fi

	if [[ "${key_path}" = /* ]]; then
		printf '%s\n' "${key_path}"
		return
	fi

	if [ -f "${key_path}" ]; then
		readlink -f "${key_path}"
		return
	fi

	if [ -n "${NIXBOT_CONFIG_DIR}" ] && [ -f "${NIXBOT_CONFIG_DIR}/${key_path}" ]; then
		printf '%s/%s\n' "${NIXBOT_CONFIG_DIR}" "${key_path}"
		return
	fi

	if [ -n "${NIXBOT_CONFIG_DIR}" ] && [ -f "${NIXBOT_CONFIG_DIR}/../${key_path}" ]; then
		printf '%s/../%s\n' "${NIXBOT_CONFIG_DIR}" "${key_path}"
		return
	fi

	if [ -n "${NIXBOT_CONFIG_DIR}" ]; then
		printf '%s/../%s\n' "${NIXBOT_CONFIG_DIR}" "${key_path}"
		return
	fi

	printf '%s\n' "${key_path}"
}

resolve_runtime_key_file() {
	local key_path="$1" require_age="${2:-0}"
	local src_path="" out_file="" decrypt_identity="" age_stderr_file=""
	local decrypt_errors_file="" candidate_count=0 readable_candidate_count=0

	src_path="$(resolve_key_source_path "${key_path}")"
	if [ ! -f "${src_path}" ]; then
		printf '%s\n' "${src_path}"
		return
	fi

	if [ "${require_age}" -eq 1 ] && [[ "${src_path}" != *.age ]]; then
		echo "Provided key path must point to an .age file: ${key_path} (resolved: ${src_path})" >&2
		return 1
	fi

	if [[ "${src_path}" = *.age ]]; then
		require_cmds age
		ensure_tmp_dir
		out_file="$(tmp_runtime_mktemp secrets "key.XXXXXX")"
		decrypt_errors_file="$(tmp_runtime_mktemp secrets "age-errors.XXXXXX")"
		while IFS= read -r decrypt_identity; do
			[ -n "${decrypt_identity}" ] || continue
			candidate_count=$((candidate_count + 1))
			if [ ! -f "${decrypt_identity}" ]; then
				echo "Skipping missing decrypt identity: ${decrypt_identity} for ${src_path}" >&2
				continue
			fi
			readable_candidate_count=$((readable_candidate_count + 1))
			age_stderr_file="$(tmp_runtime_mktemp secrets "age-stderr.XXXXXX")"
			if age --decrypt -i "${decrypt_identity}" -o "${out_file}" "${src_path}" 2>"${age_stderr_file}"; then
				chmod 600 "${out_file}"
				rm -f "${age_stderr_file}" "${decrypt_errors_file}"
				printf '%s\n' "${out_file}"
				return
			fi
			{
				printf 'Failed decrypt identity: %s for %s\n' "${decrypt_identity}" "${src_path}"
				cat "${age_stderr_file}"
			} >>"${decrypt_errors_file}"
			rm -f "${age_stderr_file}" "${out_file}"
			out_file="$(tmp_runtime_mktemp secrets "key.XXXXXX")"
		done < <(emit_age_decrypt_identity_candidates)
		if [ "${candidate_count}" -eq 0 ]; then
			echo "No decrypt identity candidates configured for ${src_path}" >&2
		elif [ "${readable_candidate_count}" -eq 0 ]; then
			echo "No decrypt identity files found for ${src_path}" >&2
		else
			echo "Unable to decrypt ${src_path} with the available identities" >&2
			if [ -s "${decrypt_errors_file}" ]; then
				cat "${decrypt_errors_file}" >&2
			fi
		fi
		[ ! -f "${out_file}" ] || rm -f "${out_file}"
		[ ! -f "${decrypt_errors_file}" ] || rm -f "${decrypt_errors_file}"
		return 1
	fi

	printf '%s\n' "${src_path}"
}

load_all_hosts_json() {
	local output=""

	run_supervised_stdout_capture output "" nix eval --json --no-write-lock-file .#nixosConfigurations --apply builtins.attrNames 2>/dev/null || return "$?"
	printf '%s\n' "${output}"
}

##### Host Selection #####

parse_host_selectors_json() {
	local all_hosts_json="$1" raw_selectors="$2" imply_all_on_only_exclusions="$3"
	local token="" selector="" host="" matched="" exclusion=0
	local selected_json="" excluded_json=""
	local -a all_hosts=() selected_hosts=() excluded_hosts=()
	declare -A selected_host_set=() excluded_host_set=()

	if [ -z "${raw_selectors}" ]; then
		jq -cn '{selected: [], excluded: []}'
		return
	fi

	if [ "${raw_selectors}" = "all" ]; then
		jq -cn --argjson selected "${all_hosts_json}" '{selected: $selected, excluded: []}'
		return
	fi

	json_array_to_bash_array "${all_hosts_json}" all_hosts

	while IFS= read -r token; do
		[ -n "${token}" ] || continue

		exclusion=0
		selector="${token}"
		if [[ "${token}" == '-'* ]]; then
			exclusion=1
			selector="${token#-}"
			[ -n "${selector}" ] || selector="${token}"
		fi

		if [ "${selector}" = "all" ]; then
			for host in "${all_hosts[@]}"; do
				if [ "${exclusion}" -eq 1 ]; then
					if [ -z "${excluded_host_set["${host}"]+x}" ]; then
						excluded_host_set["${host}"]=1
						excluded_hosts+=("${host}")
					fi
				elif [ -z "${selected_host_set["${host}"]+x}" ]; then
					selected_host_set["${host}"]=1
					selected_hosts+=("${host}")
				fi
			done
			continue
		fi

		if host_token_is_glob "${selector}"; then
			matched=0
			for host in "${all_hosts[@]}"; do
				# shellcheck disable=SC2053
				if [[ "${host}" == ${selector} ]]; then
					matched=1
					if [ "${exclusion}" -eq 1 ]; then
						if [ -z "${excluded_host_set["${host}"]+x}" ]; then
							excluded_host_set["${host}"]=1
							excluded_hosts+=("${host}")
						fi
					elif [ -z "${selected_host_set["${host}"]+x}" ]; then
						selected_host_set["${host}"]=1
						selected_hosts+=("${host}")
					fi
				fi
			done
			if [ "${matched}" -eq 0 ]; then
				if [ "${exclusion}" -eq 1 ]; then
					if [ -z "${excluded_host_set["${selector}"]+x}" ]; then
						excluded_host_set["${selector}"]=1
						excluded_hosts+=("${selector}")
					fi
				elif [ -z "${selected_host_set["${selector}"]+x}" ]; then
					selected_host_set["${selector}"]=1
					selected_hosts+=("${selector}")
				fi
			fi
			continue
		fi

		if [ "${exclusion}" -eq 1 ]; then
			if [ -z "${excluded_host_set["${selector}"]+x}" ]; then
				excluded_host_set["${selector}"]=1
				excluded_hosts+=("${selector}")
			fi
			continue
		fi

		if [ -z "${selected_host_set["${selector}"]+x}" ]; then
			selected_host_set["${selector}"]=1
			selected_hosts+=("${selector}")
		fi
	done < <(emit_normalized_hosts "${raw_selectors}")

	if [ "${imply_all_on_only_exclusions}" -eq 1 ] && [ "${#selected_hosts[@]}" -eq 0 ] && [ "${#excluded_hosts[@]}" -gt 0 ]; then
		for host in "${all_hosts[@]}"; do
			if [ -z "${selected_host_set["${host}"]+x}" ]; then
				selected_host_set["${host}"]=1
				selected_hosts+=("${host}")
			fi
		done
	fi

	selected_json="$(bash_args_to_json_array "${selected_hosts[@]}")"
	excluded_json="$(bash_args_to_json_array "${excluded_hosts[@]}")"

	jq -cn --argjson selected "${selected_json}" --argjson excluded "${excluded_json}" \
		'{selected: $selected, excluded: $excluded}'
}

group_exists() {
	local group="$1"
	jq -e --arg group "${group}" 'has($group)' <<<"${NIXBOT_GROUPS_JSON}" >/dev/null
}

group_hosts_for() {
	local group="$1"
	jq -r --arg group "${group}" '
    .[$group] | if type == "array" then .[] else empty end
  ' <<<"${NIXBOT_GROUPS_JSON}"
}

group_dependency_exclusions_for() {
	local group="$1"
	jq -r --arg group "${group}" '
    .[$group] | if type == "array" then .[] else empty end
  ' <<<"${NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON}"
}

validate_group_shapes() {
	local invalid=""

	invalid="$(jq -r '
    to_entries
    | map(select(.value | type != "array") | .key)
    | join(", ")
  ' <<<"${NIXBOT_GROUPS_JSON}")"
	[ -z "${invalid}" ] || die "Nixbot groups must be direct host lists; invalid groups: ${invalid}"
}

append_group_hosts() {
	local group="$1" host=""

	group_exists "${group}" || die "Unknown group requested: ${group}"
	if [ -n "${GROUP_SELECTED_SET["${group}"]+x}" ]; then
		return 0
	fi

	GROUP_SELECTED_SET["${group}"]=1
	GROUP_SELECTED_NAMES+=("${group}")

	while IFS= read -r host; do
		[ -n "${host}" ] || continue
		if [ -z "${GROUP_SELECTED_HOST_SET["${host}"]+x}" ]; then
			GROUP_SELECTED_HOST_SET["${host}"]=1
			GROUP_SELECTED_HOSTS+=("${host}")
		fi
	done < <(group_hosts_for "${group}")

	while IFS= read -r host; do
		[ -n "${host}" ] || continue
		if [ -z "${GROUP_DEPENDENCY_EXCLUDED_HOST_SET["${host}"]+x}" ]; then
			GROUP_DEPENDENCY_EXCLUDED_HOST_SET["${host}"]=1
			GROUP_DEPENDENCY_EXCLUDED_HOSTS+=("${host}")
		fi
	done < <(group_dependency_exclusions_for "${group}")
}

parse_group_selectors_json() {
	local token="" selected_json="" groups_json="" dependency_excluded_json=""

	declare -gA GROUP_SELECTED_HOST_SET
	declare -gA GROUP_SELECTED_SET
	declare -gA GROUP_DEPENDENCY_EXCLUDED_HOST_SET
	GROUP_SELECTED_HOSTS=()
	GROUP_SELECTED_NAMES=()
	GROUP_DEPENDENCY_EXCLUDED_HOSTS=()
	GROUP_SELECTED_HOST_SET=()
	GROUP_SELECTED_SET=()
	GROUP_DEPENDENCY_EXCLUDED_HOST_SET=()
	validate_group_shapes

	while IFS= read -r token; do
		[ -n "${token}" ] || continue
		append_group_hosts "${token}"
	done < <(emit_normalized_hosts "${GROUPS_RAW}")

	selected_json="$(bash_args_to_json_array "${GROUP_SELECTED_HOSTS[@]}")"
	groups_json="$(bash_args_to_json_array "${GROUP_SELECTED_NAMES[@]}")"
	dependency_excluded_json="$(bash_args_to_json_array "${GROUP_DEPENDENCY_EXCLUDED_HOSTS[@]}")"
	jq -cn \
		--argjson selected "${selected_json}" \
		--argjson groups "${groups_json}" \
		--argjson dependencyExcluded "${dependency_excluded_json}" \
		'{selected: $selected, groups: $groups, dependencyExcluded: $dependencyExcluded}'
}

host_dependencies_for() {
	local node="$1"
	host_predecessors_for "${node}" dependency
}

# Emit all ordering predecessors (deps + after) for a host.
host_predecessors_for() {
	local node="$1" mode="${2:-all}"
	local parent=""

	parent="$(host_parent_for "${node}")"
	jq -r --arg h "${node}" --arg parent "${parent}" --arg mode "${mode}" '
    (
      (.[$h].deps // [])
      + (if $mode == "all" then (.[$h].after // []) else [] end)
      + (if $parent == "" then [] else [$parent] end)
    )
    | unique
    | .[]
  ' <<<"${NIXBOT_HOSTS_JSON}"
}

host_skip_enabled() {
	local node="$1" raw_value=""

	raw_value="$(jq -r --arg h "${node}" '.[$h].skip // false' <<<"${NIXBOT_HOSTS_JSON}")"
	case "${raw_value}" in
	true)
		return 0
		;;
	false)
		return 1
		;;
	*)
		die "Unsupported skip value for ${node}: ${raw_value}"
		;;
	esac
}

host_deploy_mode() {
	local node="$1" raw_value=""

	raw_value="$(jq -r --arg h "${node}" '.[$h].deploy // "strict"' <<<"${NIXBOT_HOSTS_JSON}")"
	case "${raw_value}" in
	strict | optional | skip)
		printf '%s\n' "${raw_value}"
		;;
	*)
		die "Unsupported deploy policy for ${node}: ${raw_value}"
		;;
	esac
}

host_optional_deploy_enabled() {
	[ "$(host_deploy_mode "$1")" = "optional" ]
}

host_deploy_stage_skipped() {
	[ "$(host_deploy_mode "$1")" = "skip" ]
}

host_wait_seconds() {
	local node="$1"
	jq -r --arg h "${node}" '.[$h].wait // 0' <<<"${NIXBOT_HOSTS_JSON}"
}

host_parent_for() {
	local node="$1"
	jq -r --arg h "${node}" '.[$h].parent // ""' <<<"${NIXBOT_HOSTS_JSON}"
}

host_target_for() {
	local node="$1"

	jq -r --arg h "${node}" --arg default "${node}" '
    (.[$h].target // "") as $target |
    if $target == "" then $default else $target end
  ' <<<"${NIXBOT_HOSTS_JSON}"
}

host_parent_resource_for() {
	local node="$1"
	jq -r --arg h "${node}" '.[$h].resourceId // $h' <<<"${NIXBOT_HOSTS_JSON}"
}

host_parent_reconcile_template_for() {
	local node="$1"
	jq -r --arg h "${node}" --arg default "${NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE}" \
		'.[$h].parentReconcileCommand // $default' <<<"${NIXBOT_HOSTS_JSON}"
}

host_parent_settle_template_for() {
	local node="$1"
	jq -r --arg h "${node}" --arg default "${NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE}" \
		'.[$h].parentSettleCommand // $default' <<<"${NIXBOT_HOSTS_JSON}"
}

build_host_cache_url_for() {
	local build_host="$1"

	if [ -n "${BUILD_CACHE_URL}" ] && build_host_matches_cache_host "${build_host}"; then
		printf '%s\n' "${BUILD_CACHE_URL}"
	fi
}

require_build_host_cache_config() {
	local build_host="$1" cache_url=""

	cache_url="$(build_host_cache_url_for "${build_host}")"

	if [ -n "${cache_url}" ]; then
		return 0
	fi

	if [ -z "${BUILD_CACHE_URL}" ] && [ -z "${BUILD_CACHE_HOST}" ]; then
		die "Remote deploy build on ${build_host} requires config.registries.nix.url" \
			"and config.registries.nix.host in ${NIXBOT_CONFIG_PATH}"
	fi
	if [ -z "${BUILD_CACHE_URL}" ]; then
		die "Remote deploy build on ${build_host} requires config.registries.nix.url" \
			"in ${NIXBOT_CONFIG_PATH} (config.registries.nix.host='${BUILD_CACHE_HOST}')"
	fi
	if [ -z "${BUILD_CACHE_HOST}" ]; then
		die "Remote deploy build on ${build_host} requires config.registries.nix.host" \
			"in ${NIXBOT_CONFIG_PATH} for cache '${BUILD_CACHE_URL}'"
	fi

	die "Remote deploy build on ${build_host} cannot use cache '${BUILD_CACHE_URL}':" \
		"config.registries.nix.host is '${BUILD_CACHE_HOST}'." \
		"Use --build-host ${BUILD_CACHE_HOST} or set --build-cache-host ${build_host}."
}

remote_build_deploy_uses_local_relay() {
	[ "${BUILD_HOST}" != "local" ] && [ "$(effective_build_host_deploy_mode)" = "local-copy" ]
}

resolved_target_host_for_role() {
	local role_host="$1" target_info="" target=""

	target_info="$(resolve_deploy_target "${role_host}")" || return 1
	target="$(jq -r '.target // empty' <<<"${target_info}")"
	[ -n "${target}" ] || target="${role_host}"
	ssh_host_from_target "${target}"
}

build_host_matches_configured_host() {
	local build_host="$1" configured_host="$2" build_target="" configured_target=""

	[ -n "${configured_host}" ] || return 1
	[ "${build_host}" = "${configured_host}" ] && return 0

	build_target="$(resolved_target_host_for_role "${build_host}" 2>/dev/null || true)"
	configured_target="$(resolved_target_host_for_role "${configured_host}" 2>/dev/null || true)"

	[ -n "${build_target}" ] &&
		[ -n "${configured_target}" ] &&
		[ "${build_target}" = "${configured_target}" ]
}

host_resource_for_role() {
	local role="$1" inventory_host=""

	inventory_host="$(inventory_host_for_role "${role}")" || return 1
	jq -r --arg h "${inventory_host}" '.[$h].resourceId // $h' <<<"${NIXBOT_HOSTS_JSON}"
}

build_host_shares_store_with_node() {
	local node="$1" build_resource="" node_resource=""

	build_resource="$(host_resource_for_role "${BUILD_HOST}")" || return 1
	node_resource="$(host_resource_for_role "${node}")" || return 1

	[ -n "${build_resource}" ] && [ "${build_resource}" = "${node_resource}" ]
}

build_host_matches_cache_host() {
	local build_host="${1:-${BUILD_HOST}}"

	build_host_matches_configured_host "${build_host}" "${BUILD_CACHE_HOST}"
}

effective_build_host_deploy_mode() {
	case "${BUILD_HOST_DEPLOY_MODE}" in
	cache | local-copy)
		printf '%s\n' "${BUILD_HOST_DEPLOY_MODE}"
		;;
	auto)
		if ! build_host_matches_cache_host; then
			printf 'local-copy\n'
		else
			printf 'cache\n'
		fi
		;;
	esac
}

copy_remote_build_closure_to_local_store() {
	local node="$1" store_uri="$2" nix_sshopts="$3" out_path="$4" remote_copy_output=""
	local -a copy_cmd=()

	copy_cmd=(nix copy --from "${store_uri}" "${out_path}")
	echo "Copying built closure from ${BUILD_HOST} to local store: ${out_path}" >&2

	if ! run_remote_store_command_with_retry \
		remote_copy_output \
		"Remote build copy from ${BUILD_HOST}" \
		"${nix_sshopts}" \
		"${node}" \
		"${out_path}" \
		-- \
		"${copy_cmd[@]}"; then
		echo "Failed to copy built closure from ${BUILD_HOST}: ${out_path}" >&2
		return 1
	fi
	if ! nix path-info --closure-size --human-readable "${out_path}" >&2; then
		echo "Unable to resolve closure size for ${node}: ${out_path}" >&2
		return 1
	fi
}

wait_before_host_phase() {
	local node="$1" phase="$2" wait_secs=""

	wait_secs="$(host_wait_seconds "${node}")"
	if [ "${wait_secs}" -gt 0 ] 2>/dev/null; then
		echo "[${node}] ${phase} | waiting ${wait_secs}s before ${phase}" >&2
		sleep_for_retry_or_signal "${wait_secs}" || return "$?"
	fi
}

expand_selected_hosts_json() {
	local selected_json="$1" all_hosts_json="$2" node="" dep=""
	local -a queue=() expanded_hosts=()
	declare -A all_host_set=()
	declare -A seen_host_set=()

	json_array_to_bash_set "${all_hosts_json}" all_host_set
	json_array_to_bash_array "${selected_json}" queue

	while [ "${#queue[@]}" -gt 0 ]; do
		node="${queue[0]}"
		queue=("${queue[@]:1}")

		[ -n "${node}" ] || continue
		[ -n "${all_host_set["${node}"]+x}" ] || die "Unknown host requested: ${node}"
		if [ -n "${seen_host_set["${node}"]+x}" ]; then
			continue
		fi

		seen_host_set["${node}"]=1
		expanded_hosts+=("${node}")

		while IFS= read -r dep; do
			[ -n "${dep}" ] || continue
			if [ -z "${all_host_set["${dep}"]+x}" ]; then
				die "Unknown dependency declared for ${node}: ${dep}"
			fi
			if [ -z "${seen_host_set["${dep}"]+x}" ]; then
				queue+=("${dep}")
			fi
		done < <(host_dependencies_for "${node}")
	done

	bash_args_to_json_array "${expanded_hosts[@]}"
}

order_selected_hosts_json() {
	local selected_json="$1" all_hosts_json="$2" node="" dep="" progress=""
	local pass=0 wanted_control=0 node_is_control=0 class_progress=0 controller_host=""
	local control_plane_started=0
	local -a selected_hosts=() runnable_selected_hosts=() skipped_hosts=() ordered_hosts=() control_plane_hosts=()
	declare -A all_host_set=()
	declare -A selected_host_set=()
	declare -A control_plane_host_set=()
	declare -A emitted_host_set=()
	declare -A indegree=()
	declare -A dependents=()
	declare -A edge_set=()

	json_array_to_bash_array "${selected_json}" selected_hosts
	json_array_to_bash_set "${all_hosts_json}" all_host_set
	json_array_to_bash_array "${NIXBOT_CONTROL_PLANE_HOSTS_JSON}" control_plane_hosts
	json_array_to_bash_set "${NIXBOT_CONTROL_PLANE_HOSTS_JSON}" control_plane_host_set
	controller_host="${control_plane_hosts[0]:-}"

	for node in "${selected_hosts[@]}"; do
		[ -n "${node}" ] || continue
		if host_skip_enabled "${node}"; then
			skipped_hosts+=("${node}")
			continue
		fi
		runnable_selected_hosts+=("${node}")
		selected_host_set["${node}"]=1
		indegree["${node}"]=0
	done

	for node in "${runnable_selected_hosts[@]}"; do
		[ -n "${node}" ] || continue
		while IFS= read -r dep; do
			[ -n "${dep}" ] || continue
			if [ -z "${all_host_set["${dep}"]+x}" ]; then
				die "Unknown dependency/ordering host declared for ${node}: ${dep}"
			fi
			if [ -n "${selected_host_set["${dep}"]+x}" ]; then
				indegree["${node}"]=$((indegree["${node}"] + 1))
				dependents["${dep}"]+="${node}"$'\n'
				edge_set["${dep}>${node}"]=1
			fi
		done < <(host_predecessors_for "${node}")
	done

	# Treat the controller and registries as one ordered unit. Registry hosts are
	# distinct only when the inventory places them outside the controller.
	if [ -n "${controller_host}" ] && [ -n "${selected_host_set["${controller_host}"]+x}" ]; then
		for node in "${control_plane_hosts[@]:1}"; do
			[ -n "${selected_host_set["${node}"]+x}" ] || continue
			[ -z "${edge_set["${controller_host}>${node}"]+x}" ] || continue
			indegree["${node}"]=$((indegree["${node}"] + 1))
			dependents["${controller_host}"]+="${node}"$'\n'
		done
	fi

	while [ "${#ordered_hosts[@]}" -lt "${#runnable_selected_hosts[@]}" ]; do
		progress=0
		for pass in 0 1; do
			if [ "${CONTROL_PLANE_FIRST}" -eq 1 ] || [ "${control_plane_started}" -eq 1 ]; then
				wanted_control=$((1 - pass))
			else
				wanted_control="${pass}"
			fi
			while :; do
				class_progress=0
				for node in "${runnable_selected_hosts[@]}"; do
					[ -n "${node}" ] || continue
					[ -z "${emitted_host_set["${node}"]+x}" ] || continue
					[ "${indegree["${node}"]}" -eq 0 ] || continue
					node_is_control=0
					[ -z "${control_plane_host_set["${node}"]+x}" ] || node_is_control=1
					[ "${node_is_control}" -eq "${wanted_control}" ] || continue

					emitted_host_set["${node}"]=1
					ordered_hosts+=("${node}")
					[ "${node_is_control}" -eq 0 ] || control_plane_started=1
					class_progress=1
					progress=1
					while IFS= read -r dep; do
						[ -n "${dep}" ] || continue
						indegree["${dep}"]=$((indegree["${dep}"] - 1))
					done <<<"${dependents["${node}"]:-}"
				done
				[ "${class_progress}" -eq 1 ] || break
			done
			[ "${progress}" -eq 0 ] || break
		done

		if [ "${progress}" -eq 0 ]; then
			local -a cycle_hosts=()
			for node in "${runnable_selected_hosts[@]}"; do
				[ -n "${node}" ] || continue
				if [ -z "${emitted_host_set["${node}"]+x}" ]; then
					cycle_hosts+=("${node}")
				fi
			done
			die "Host dependency cycle detected among: ${cycle_hosts[*]}"
		fi
	done

	ordered_hosts+=("${skipped_hosts[@]}")

	bash_args_to_json_array "${ordered_hosts[@]}"
}

selected_host_levels_json() {
	local selected_json="$1" node="" dep="" dep_level="" node_level=""
	local max_level=0 level="" class_floor=0 active_class="" node_class="" controller_host=""
	local -a selected_hosts=() control_plane_hosts=()
	declare -A selected_host_set=()
	declare -A control_plane_host_set=()
	declare -A host_level=()

	json_array_to_bash_array "${selected_json}" selected_hosts
	json_array_to_bash_set "${selected_json}" selected_host_set
	json_array_to_bash_array "${NIXBOT_CONTROL_PLANE_HOSTS_JSON}" control_plane_hosts
	json_array_to_bash_set "${NIXBOT_CONTROL_PLANE_HOSTS_JSON}" control_plane_host_set
	controller_host="${control_plane_hosts[0]:-}"

	for node in "${selected_hosts[@]}"; do
		[ -n "${node}" ] || continue
		node_class=regular
		[ -z "${control_plane_host_set["${node}"]+x}" ] || node_class=control
		if [ -n "${active_class}" ] && [ "${node_class}" != "${active_class}" ]; then
			class_floor=$((max_level + 1))
		fi
		active_class="${node_class}"
		node_level="${class_floor}"
		while IFS= read -r dep; do
			[ -n "${dep}" ] || continue
			if [ -n "${selected_host_set["${dep}"]+x}" ]; then
				dep_level="${host_level["${dep}"]:-}"
				[ -n "${dep_level}" ] || die "Predecessor level missing for ${node}: ${dep}"
				if [ $((dep_level + 1)) -gt "${node_level}" ]; then
					node_level=$((dep_level + 1))
				fi
			fi
		done < <(host_predecessors_for "${node}")

		if [ "${node_class}" = control ] && [ -n "${controller_host}" ] &&
			[ "${node}" != "${controller_host}" ] &&
			[ -n "${selected_host_set["${controller_host}"]+x}" ]; then
			dep_level="${host_level["${controller_host}"]:-}"
			[ -n "${dep_level}" ] || die "Controller level missing for registry host ${node}"
			if [ $((dep_level + 1)) -gt "${node_level}" ]; then
				node_level=$((dep_level + 1))
			fi
		fi

		host_level["${node}"]="${node_level}"
		if [ "${node_level}" -gt "${max_level}" ]; then
			max_level="${node_level}"
		fi
	done

	{
		for ((level = 0; level <= max_level; level++)); do
			for node in "${selected_hosts[@]}"; do
				[ -n "${node}" ] || continue
				if [ "${host_level["${node}"]}" -eq "${level}" ]; then
					printf '%s\t%s\n' "${level}" "${node}"
				fi
			done
		done
	} | jq -Rn '
    reduce inputs as $line ({};
      ($line | split("\t")) as $parts
      | .[$parts[0]] = (.[$parts[0]] // []) + [$parts[1]]
    )
    | to_entries
    | sort_by(.key | tonumber)
    | map(.value)
  '
}

host_deploy_domain() {
	local node="$1" current="" parent=""
	declare -A visited=()
	current="${node}"

	while true; do
		if [ -n "${visited["${current}"]+x}" ]; then
			die "Host parent cycle detected while resolving deploy domain for ${node}: ${current}"
		fi
		visited["${current}"]=1
		parent="$(host_parent_for "${current}")"
		if [ -z "${parent}" ]; then
			printf 'parent:%s\n' "${current}"
			return 0
		fi
		current="${parent}"
	done
}

capacity_bound_host_levels_json() {
	local levels_json="$1" level_group="" node="" domain="" count=0
	local -a pending_hosts=() next_pending_hosts=() batch_hosts=()
	declare -A domain_counts=()

	{
		while IFS= read -r level_group; do
			[ -n "${level_group}" ] || continue
			mapfile -t pending_hosts < <(jq -r '.[]' <<<"${level_group}")
			while [ "${#pending_hosts[@]}" -gt 0 ]; do
				next_pending_hosts=()
				batch_hosts=()
				domain_counts=()
				for node in "${pending_hosts[@]}"; do
					domain="$(host_deploy_domain "${node}")"
					count="${domain_counts["${domain}"]:-0}"
					if [ "${count}" -ge "${NIXBOT_PARALLEL_JOBS_PER_DOMAIN}" ]; then
						next_pending_hosts+=("${node}")
						continue
					fi
					batch_hosts+=("${node}")
					domain_counts["${domain}"]=$((count + 1))
				done
				[ "${#batch_hosts[@]}" -gt 0 ] || die "Deploy concurrency policy produced an empty wave"
				bash_args_to_json_array "${batch_hosts[@]}"
				pending_hosts=("${next_pending_hosts[@]}")
			done
		done < <(jq -c '.[]' <<<"${levels_json}")
	} | jq -sc '.'
}

validate_selected_hosts() {
	local selected_json="$1" all_hosts_json="$2" invalid=""

	invalid="$(jq -n --argjson selected "${selected_json}" --argjson all "${all_hosts_json}" '$selected - $all')"

	if [ "$(jq 'length' <<<"${invalid}")" -gt 0 ]; then
		die "Unknown hosts requested: $(jq -r 'join(", ")' <<<"${invalid}")"
	fi

	[ "$(jq 'length' <<<"${selected_json}")" -gt 0 ] || die "No hosts selected"
}

validate_excluded_hosts() {
	local excluded_json="$1" all_hosts_json="$2" invalid=""

	invalid="$(jq -n --argjson excluded "${excluded_json}" --argjson all "${all_hosts_json}" '$excluded - $all')"

	if [ "$(jq 'length' <<<"${invalid}")" -gt 0 ]; then
		die "Unknown hosts excluded: $(jq -r 'join(", ")' <<<"${invalid}")"
	fi
}

apply_host_exclusions_json() {
	local selected_json="$1" excluded_json="$2"

	jq -cn --argjson selected "${selected_json}" --argjson excluded "${excluded_json}" '$selected - $excluded'
}

apply_dependency_exclusions_json() {
	local selected_json="$1" direct_json="$2" excluded_json="$3"

	jq -cn --argjson selected "${selected_json}" --argjson direct "${direct_json}" --argjson excluded "${excluded_json}" '
    def dependency_excluded($host):
      (($excluded | index($host)) != null) and (($direct | index($host)) == null);
    $selected | map(select(dependency_excluded(.) | not))
  '
}

validate_selected_host_execution_policies() {
	local selected_json="$1" node="" dep=""
	local -a selected_hosts=() deps=()

	json_array_to_bash_array "${selected_json}" selected_hosts

	for node in "${selected_hosts[@]}"; do
		[ -n "${node}" ] || continue
		if host_skip_enabled "${node}"; then
			continue
		fi

		mapfile -t deps < <(host_dependencies_for "${node}")
		for dep in "${deps[@]}"; do
			[ -n "${dep}" ] || continue
			if host_skip_enabled "${dep}"; then
				die "Host ${node} cannot depend on skipped host ${dep}"
			fi
			if [ "$(host_deploy_mode "${dep}")" != "strict" ]; then
				die "Host ${node} cannot depend on non-strict deploy host ${dep}"
			fi
		done
	done
}

filter_runnable_hosts_json() {
	local selected_json="$1" node=""
	local -a selected_hosts=() runnable_hosts=()

	FULLY_SKIPPED_HOSTS=()
	json_array_to_bash_array "${selected_json}" selected_hosts

	for node in "${selected_hosts[@]}"; do
		[ -n "${node}" ] || continue
		if host_skip_enabled "${node}"; then
			FULLY_SKIPPED_HOSTS+=("${node}")
			continue
		fi
		runnable_hosts+=("${node}")
	done

	bash_args_to_json_array "${runnable_hosts[@]}"
}

validate_explicit_named_route_selection() {
	local selected_json="$1" route="${NIXBOT_ROUTE_REQUEST:-auto}"

	case "${route}" in cf | ts) ;; *) return 0 ;; esac
	jq -e --argjson selected "${selected_json}" '
    . as $hosts | any($selected[]; $hosts[.].routing.effective == true)
  ' <<<"${NIXBOT_HOSTS_JSON}" >/dev/null ||
		die "explicit route ${route} does not affect any selected host path"
}

resolve_selected_hosts_json() {
	local all_hosts_json="$1" group_selection_json="" host_scope_json="" host_selection_json=""
	local direct_selected_json="" selected_json="" excluded_json="" dependency_excluded_json="[]" ordered_json=""

	host_scope_json="${all_hosts_json}"
	if [ -n "${GROUPS_RAW}" ]; then
		group_selection_json="$(parse_group_selectors_json)" || return "$?"
		host_scope_json="$(jq -c '.selected' <<<"${group_selection_json}")"
		dependency_excluded_json="$(jq -c '.dependencyExcluded' <<<"${group_selection_json}")"
		validate_selected_hosts "${host_scope_json}" "${all_hosts_json}"
		validate_excluded_hosts "${dependency_excluded_json}" "${all_hosts_json}"
	fi

	host_selection_json="$(parse_host_selectors_json "${host_scope_json}" "${HOSTS_RAW}" 1)" || return "$?"
	selected_json="$(jq -c '.selected' <<<"${host_selection_json}")"
	direct_selected_json="${selected_json}"
	excluded_json="$(jq -c '.excluded' <<<"${host_selection_json}")"
	validate_selected_hosts "${selected_json}" "${host_scope_json}"
	validate_excluded_hosts "${excluded_json}" "${host_scope_json}"
	selected_json="$(apply_host_exclusions_json "${selected_json}" "${excluded_json}")"
	validate_selected_hosts "${selected_json}" "${all_hosts_json}"
	direct_selected_json="${selected_json}"
	selected_json="$(expand_selected_hosts_json "${selected_json}" "${all_hosts_json}")"
	selected_json="$(apply_dependency_exclusions_json "${selected_json}" "${direct_selected_json}" "${dependency_excluded_json}")"
	selected_json="$(apply_host_exclusions_json "${selected_json}" "${excluded_json}")"
	validate_selected_hosts "${selected_json}" "${all_hosts_json}"
	validate_selected_host_execution_policies "${selected_json}"
	ordered_json="$(order_selected_hosts_json "${selected_json}" "${all_hosts_json}")" || return "$?"
	validate_explicit_named_route_selection "${ordered_json}"
	printf '%s\n' "${ordered_json}"
}

validate_required_host_coverage() {
	local selected_json="$1" all_hosts_json="$2" host="" required_json="" missing_json=""
	local -a required_hosts=()

	[ -n "${REQUIRED_HOSTS_RAW}" ] || return 0
	while IFS= read -r host; do
		[ -n "${host}" ] || continue
		valid_host_name "${host}" || {
			echo "Required deployment host is not an exact valid host name: ${host}" >&2
			return 1
		}
		required_hosts+=("${host}")
	done < <(emit_normalized_hosts "${REQUIRED_HOSTS_RAW}")
	[ "${#required_hosts[@]}" -gt 0 ] || {
		echo "--require-hosts cannot be empty" >&2
		return 1
	}
	required_json="$(bash_args_to_json_array "${required_hosts[@]}")"
	validate_selected_hosts "${required_json}" "${all_hosts_json}" || return "$?"
	selected_json="$(filter_runnable_hosts_json "${selected_json}")" || return "$?"
	missing_json="$(jq -cn --argjson required "${required_json}" --argjson selected "${selected_json}" '$required - $selected')"
	if [ "$(jq 'length' <<<"${missing_json}")" -ne 0 ]; then
		echo "Resolved deployment selection does not cover required hosts: $(jq -r 'join(", ")' <<<"${missing_json}")" >&2
		return 1
	fi
}

prepare_run_context() {
	local -n prc_selected_json_out_ref="$1"
	local config_json="" config_bundle="" all_hosts_json=""

	if [ -n "${NIXBOT_CONFIG_PATH}" ]; then
		config_bundle="$(load_deploy_config_bundle "${NIXBOT_CONFIG_PATH}")"
		config_json="$(jq -c '.config' <<<"${config_bundle}")"
		init_deploy_settings "${config_json}" "${config_bundle}"
	fi

	all_hosts_json="$(load_all_hosts_json)"
	# Keep this as an in-process write: init_deploy_settings mutates global
	# deploy defaults/host metadata that must survive after this helper returns.
	# shellcheck disable=SC2034
	if ! prc_selected_json_out_ref="$(resolve_selected_hosts_json "${all_hosts_json}")"; then
		exit 1
	fi
	validate_required_host_coverage "${prc_selected_json_out_ref}" "${all_hosts_json}" || exit 1
}

renderable_selected_hosts() {
	local selected_json="$1" node=""
	local -a selected_hosts=()

	json_array_to_bash_array "${selected_json}" selected_hosts
	for node in "${selected_hosts[@]}"; do
		[ -n "${node}" ] || continue
		host_skip_enabled "${node}" && continue
		printf '%s\n' "${node}"
	done
}

annotate_selected_host() {
	local node="$1" mode="" wait_secs="" parent_host="" target="" annotation="" via=""

	target="$(host_target_for "${node}")"
	annotation="target: ${target}"
	mode="$(host_deploy_mode "${node}")"
	if [ "${mode}" != "strict" ]; then
		annotation="${annotation}, deploy: ${mode}"
	fi
	wait_secs="$(host_wait_seconds "${node}")"
	if [ "${wait_secs}" -gt 0 ] 2>/dev/null; then
		annotation="${annotation:+${annotation}, }wait: ${wait_secs}s"
	fi
	parent_host="$(host_parent_for "${node}")"
	if [ -n "${parent_host}" ]; then
		annotation="${annotation:+${annotation}, }parent: ${parent_host}"
	fi
	via="$(jq -r --arg h "${node}" '
    .[$h]
    | if (.proxyJump // "") != "" then " via " + .proxyJump
      elif (.proxyCommand // "") != "" then " via proxy-command"
      else ""
      end
  ' <<<"${NIXBOT_HOSTS_JSON}")" || return 1
	printf '%s (%s)%s\n' "${node}" "${annotation}" "${via}"
}

emit_annotated_selected_hosts() {
	local selected_json="$1" node=""
	local -a selected_hosts=()

	mapfile -t selected_hosts < <(renderable_selected_hosts "${selected_json}")
	for node in "${selected_hosts[@]}"; do
		annotate_selected_host "${node}"
	done
}

print_selected_hosts_block() {
	local selected_json="$1" node=""
	local -a selected_hosts=()

	mapfile -t selected_hosts < <(renderable_selected_hosts "${selected_json}")
	echo "Hosts:" >&2
	if [ "${#selected_hosts[@]}" -eq 0 ]; then
		echo "  - (none)" >&2
		return
	fi

	for node in "${selected_hosts[@]}"; do
		printf '  - %s\n' "$(annotate_selected_host "${node}")" >&2
	done
}

print_selected_groups_block() {
	local -a selected_groups=()

	[ -n "${GROUPS_RAW}" ] || return 0
	mapfile -t selected_groups < <(emit_normalized_hosts "${GROUPS_RAW}")
	print_host_block "Groups" "${selected_groups[@]}"
}

print_groups_block() {
	local group="" host=""
	local -a groups=() hosts=() ungrouped_hosts=()

	echo "Groups:" >&2
	mapfile -t groups < <(jq -r 'keys[]' <<<"${NIXBOT_GROUPS_JSON}")
	if [ "${#groups[@]}" -eq 0 ]; then
		echo "  - (none)" >&2
	fi

	for group in "${groups[@]}"; do
		echo "  - ${group}" >&2
		mapfile -t hosts < <(jq -r --arg group "${group}" '
      .[$group] | if type == "array" then .[] else empty end
    ' <<<"${NIXBOT_GROUPS_JSON}")
		if [ "${#hosts[@]}" -eq 0 ]; then
			echo "    - (none)" >&2
			continue
		fi
		for host in "${hosts[@]}"; do
			echo "    - ${host}" >&2
		done
	done

	mapfile -t ungrouped_hosts < <(jq -r '
    to_entries[]
    | select((.value.groups // []) | length == 0)
    | .key
  ' <<<"${NIXBOT_HOSTS_JSON}")
	if [ "${#ungrouped_hosts[@]}" -gt 0 ]; then
		echo "  - (ungrouped)" >&2
		for host in "${ungrouped_hosts[@]}"; do
			echo "    - ${host}" >&2
		done
	fi
}

print_config_override_line() {
	local override_path=""

	override_path="$(selected_config_override_path "${NIXBOT_CONFIG_PATH}")"
	if [ -n "${override_path}" ] && [ -f "${override_path}" ]; then
		echo "Config override: ${override_path}" >&2
	fi
}

log_routing_context() {
	local active="${NIXBOT_ROUTE_ACTIVE:-}" source="${NIXBOT_ROUTE_SOURCE:-}" self="${NIXBOT_ROUTE_SELF:-}"
	local requested="${NIXBOT_ROUTE_REQUEST:-auto}" provenance=""

	[ -n "${active}" ] || return 0
	provenance="$(routing_provenance "${source}" "${self}")"
	if [ "${requested}" = auto ]; then
		printf 'Route: %s (auto: %s)\n' "${active}" "${provenance}" >&2
	else
		printf 'Route: %s (%s)\n' "${active}" "${provenance}" >&2
	fi
}

log_run_context() {
	local selected_json="$1"

	log_section "nixbot"
	echo "Version: ${NIXBOT_VERSION}" >&2
	echo "Action: ${ACTION}" >&2
	echo "Started: ${NIXBOT_RUN_STARTED_AT}" >&2
	print_config_override_line
	log_routing_context
	if [ -n "${BUILD_STRATEGY_EFFECTIVE:-}" ]; then
		printf 'Build strategy: %s (requested %s)\n' "${BUILD_STRATEGY_EFFECTIVE}" "${BUILD_STRATEGY_REQUEST}" >&2
	fi
	print_selected_groups_block
	print_selected_hosts_block "${selected_json}"
	if is_deploy_style_action; then
		echo "Goal: ${GOAL}" >&2
		echo "Deploy jobs: ${NIXBOT_PARALLEL_JOBS}" >&2
		echo "Deploy jobs per domain: ${NIXBOT_PARALLEL_JOBS_PER_DOMAIN}" >&2
		echo "Build host: ${BUILD_HOST}" >&2
		if [ "${BUILD_HOST}" != "local" ]; then
			if [ "${BUILD_HOST_DEPLOY_MODE}" = "auto" ]; then
				echo "Build-host deploy mode: auto (target cache, local relay fallback)" >&2
			else
				echo "Build-host deploy mode: ${BUILD_HOST_DEPLOY_MODE}" >&2
			fi
		fi
	fi
	echo "Decrypt identities: $(announce_age_decrypt_identity_candidates)" >&2
}

##### Deploy Target / SSH Context #####

inventory_host_for_role() {
	local role="$1"

	jq -r --arg role "${role}" '
    ([to_entries[]
      | select(.value.resourceId? == $role)
      | .key] | unique) as $resources
    | if has($role) then $role
      elif ($resources | length) == 1 then $resources[0]
      elif ($resources | length) > 1
      then error("host resource maps to multiple inventory endpoints: \($role)")
      else $role
      end
  ' <<<"${NIXBOT_HOSTS_JSON}"
}

health_check_ignored_failed_system_units_for() {
	local node="$1" inventory_host=""

	inventory_host="$(inventory_host_for_role "${node}")" ||
		die "Cannot resolve host capability ${node} to one inventory endpoint"

	jq -r --arg h "${inventory_host}" \
		'.[$h].healthCheck.ignore // [] | .[]' \
		<<<"${NIXBOT_HOSTS_JSON}"
}

resolve_control_plane_hosts_json() {
	local role="" host=""
	local -a roles=() registry_roles=() hosts=()
	declare -A seen=()

	[ -z "${NIXBOT_CONTROLLER_HOST_ROLE}" ] || roles+=("${NIXBOT_CONTROLLER_HOST_ROLE}")
	mapfile -t registry_roles < <(jq -r '.[]' <<<"${NIXBOT_REGISTRY_HOST_ROLES_JSON}")
	roles+=("${registry_roles[@]}")
	for role in "${roles[@]}"; do
		[ -n "${role}" ] || continue
		host="$(inventory_host_for_role "${role}")" || return 1
		[ -z "${seen["${host}"]+x}" ] || continue
		seen["${host}"]=1
		hosts+=("${host}")
	done
	bash_args_to_json_array "${hosts[@]}"
}

host_is_control_plane() {
	local node="$1"

	jq -e --arg node "${node}" 'index($node) != null' <<<"${NIXBOT_CONTROL_PLANE_HOSTS_JSON}" >/dev/null
}

resolve_deploy_target() {
	local node="$1" inventory_host=""

	inventory_host="$(inventory_host_for_role "${node}")" ||
		die "Cannot resolve host capability ${node} to one inventory endpoint"

	jq -c --arg h "${inventory_host}" \
		--arg defUser "${NIXBOT_DEFAULT_USER}" \
		--arg defTarget "${node}" \
		--arg defPort "${NIXBOT_DEFAULT_PORT}" \
		--arg defKey "${NIXBOT_DEFAULT_KEY_PATH}" \
		--arg defKnown "${NIXBOT_DEFAULT_KNOWN_HOSTS}" \
		--arg defBKey "${NIXBOT_DEFAULT_BOOTSTRAP_KEY}" \
		--arg bootstrapKeyOverride "${NIXBOT_BOOTSTRAP_KEY_OVERRIDE}" \
		--arg defBUser "${NIXBOT_DEFAULT_BOOTSTRAP_USER}" \
		--arg defBPort "${NIXBOT_DEFAULT_BOOTSTRAP_PORT}" \
		--arg defBKeyPath "${NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH}" \
		--arg defAgeKey "${NIXBOT_DEFAULT_AGE_IDENTITY_KEY}" \
		'(.[$h] // {}) as $cfg |
	    def pick($values):
	      $values
	      | map((. // "") | tostring)
	      | map(select(. != ""))
	      | .[0] // "";
	    def portfb($v; $d): if ($v == null or $v == "") then $d else ($v | tostring) end;
	    (pick([$cfg.key, $defKey])) as $key |
	    {
	      user: pick([$cfg.user, $defUser]),
	      target: pick([$cfg.target, $defTarget]),
	      port: portfb($cfg.port; $defPort),
	      keyPath: $key,
	      knownHosts: pick([$cfg.knownHosts, $defKnown]),
	      bootstrapKey: pick([$bootstrapKeyOverride, $cfg.bootstrapKey, $key, $defBKey]),
	      bootstrapUser: pick([$cfg.operatorUser, $defBUser]),
	      bootstrapPort: portfb($cfg.bootstrapPort; portfb($cfg.port; $defBPort)),
	      bootstrapKeyPath: pick([$cfg.operatorKey, $defBKeyPath]),
	      ageIdentityKey: pick([$cfg.ageIdentityKey, $defAgeKey]),
	      proxyJump: ($cfg.proxyJump // ""),
	      proxyCommand: ($cfg.proxyCommand // "")
	    }' <<<"${NIXBOT_HOSTS_JSON}"
}

resolve_proxy_chain() {
	local start_host="$1"

	[ -n "${start_host}" ] || return 0

	jq -c \
		--arg start "${start_host}" \
		--arg defUser "${NIXBOT_DEFAULT_USER}" \
		--arg defPort "${NIXBOT_DEFAULT_PORT}" \
		--arg defKey "${NIXBOT_DEFAULT_KEY_PATH}" \
		--arg defBUser "${NIXBOT_DEFAULT_BOOTSTRAP_USER}" \
		--arg defBPort "${NIXBOT_DEFAULT_BOOTSTRAP_PORT}" \
		--arg defBKey "${NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH}" '
	    def pick($values):
	      $values
	      | map((. // "") | tostring)
	      | map(select(. != ""))
	      | .[0] // "";
	    def portfb($v; $d): if ($v == null or $v == "") then $d else ($v | tostring) end;
	    def resolve_chain($h; $visited):
	      if $h == "" then []
	      elif ($visited | index($h)) then
	        error("proxyJump cycle detected: \($visited + [$h] | join(" -> "))")
	      else
	        (.[$h] // {}) as $cfg |
	        ($cfg.target // $h) as $target |
	        (pick([$cfg.operatorUser, $defBUser])) as $operatorUser |
	        (if $operatorUser == "" then pick([$cfg.user, $defUser]) else $operatorUser end) as $user |
	        (if $operatorUser == ""
	          then portfb($cfg.port; $defPort)
	          else portfb($cfg.bootstrapPort; portfb($cfg.port; $defBPort))
	          end) as $port |
	        (if $operatorUser == ""
	          then pick([$cfg.key, $defKey])
	          else pick([$cfg.operatorKey, $defBKey])
	          end) as $keyPath |
	        ($cfg.proxyJump // "") as $next |
	        ($cfg.proxyCommand // "") as $proxyCommand |
        resolve_chain($next; $visited + [$h]) + [{
          node: $h,
          target: $target,
          port: $port,
          connectTarget: (if $user == "" then $target else "\($user)@\($target)" end),
          connectPort: $port,
          keyPath: $keyPath,
          proxyCommand: $proxyCommand
        }]
      end;
    resolve_chain($start; [])[]
  ' <<<"${NIXBOT_HOSTS_JSON}"
}

resolve_effective_proxy_chain() {
	local proxy_jump="$1" hop_json="" proxy_target=""
	local trim_local_hops=1

	[ -n "${proxy_jump}" ] || return 0

	while IFS= read -r hop_json; do
		[ -n "${hop_json}" ] || continue
		proxy_target="$(jq -r '.target' <<<"${hop_json}")"
		[ -n "${proxy_target}" ] || continue
		if [ "${trim_local_hops}" -eq 1 ] && local_host_matches_identifier "${proxy_target}"; then
			continue
		fi

		trim_local_hops=0
		printf '%s\n' "${hop_json}"
	done < <(resolve_proxy_chain "${proxy_jump}")
}

ensure_known_hosts_file() {
	local node="$1" known_hosts="$2" safe_node="" known_hosts_file=""

	ensure_tmp_dir
	safe_node="$(tr -c 'a-zA-Z0-9._-' '_' <<<"${node}")"
	known_hosts_file="${TMP_SSH_DIR}/${NODE_KNOWN_HOSTS_PREFIX}.${safe_node}"

	if [ -n "${known_hosts}" ]; then
		printf '%s\n' "${known_hosts}" >"${known_hosts_file}"
	else
		: >"${known_hosts_file}"
	fi

	chmod 600 "${known_hosts_file}"
	printf '%s\n' "${known_hosts_file}"
}

run_ssh_keyscan() {
	ssh-keyscan -T "${NIXBOT_SSH_KEYSCAN_TIMEOUT_SECS}" "$@"
}

run_quiet_ssh_keyscan() {
	run_ssh_keyscan "$@" 2>/dev/null
}

ensure_known_host() {
	local host="$1" known_hosts="$2" known_hosts_file="$3"

	if [ -n "${known_hosts}" ]; then
		return
	fi

	if ! ssh-keygen -F "${host}" -f "${known_hosts_file}" | grep -q ' ssh-ed25519 '; then
		run_ssh_keyscan -t ed25519 "${host}" >>"${known_hosts_file}" 2>/dev/null || true
	fi
	if ! ssh-keygen -F "${host}" -f "${known_hosts_file}" >/dev/null 2>&1; then
		run_ssh_keyscan "${host}" >>"${known_hosts_file}" 2>/dev/null || true
	fi
}

extract_ssh_endpoint_from_repo_url() {
	local repo_url="$1" host_part="" repo_host="" repo_port="22"

	case "${repo_url}" in
	ssh://*)
		host_part="${repo_url#ssh://}"
		host_part="${host_part#*@}"
		host_part="${host_part%%/*}"
		if [[ "${host_part}" == \[*\]:* ]]; then
			repo_host="${host_part#\[}"
			repo_host="${repo_host%%]*}"
			repo_port="${host_part##*:}"
		elif [[ "${host_part}" == \[*\] ]]; then
			repo_host="${host_part#\[}"
			repo_host="${repo_host%\]}"
		else
			repo_host="${host_part%%:*}"
			if [[ "${host_part}" == *:* ]]; then
				repo_port="${host_part##*:}"
			fi
		fi
		;;
	*@*:*)
		repo_host="${repo_url#*@}"
		repo_host="${repo_host%%:*}"
		;;
	*)
		return 1
		;;
	esac

	[ -n "${repo_host}" ] || return 1
	printf '%s\n%s\n' "${repo_host}" "${repo_port}"
}

ensure_repo_known_hosts_file_for_url() {
	local repo_url="$1" repo_host="" repo_port="" safe_host="" known_hosts_file=""
	local scanned_known_hosts=""

	{
		read -r repo_host
		read -r repo_port
	} < <(extract_ssh_endpoint_from_repo_url "${repo_url}") || return 1

	if [ -n "${NIXBOT_REPO_KNOWN_HOSTS_FILE:-}" ]; then
		known_hosts_file="${NIXBOT_REPO_KNOWN_HOSTS_FILE}"
		mkdir -p "$(dirname "${known_hosts_file}")"
	else
		ensure_tmp_dir
		safe_host="$(tr -c 'a-zA-Z0-9._-' '_' <<<"${repo_host}")"
		known_hosts_file="${TMP_SSH_DIR}/${REPO_KNOWN_HOSTS_PREFIX}.${safe_host}"
	fi

	if [ ! -s "${known_hosts_file}" ]; then
		if [ -n "${repo_port}" ] && [ "${repo_port}" != "22" ]; then
			run_supervised_stdout_capture scanned_known_hosts "" run_quiet_ssh_keyscan -H -p "${repo_port}" "${repo_host}" || true
		else
			run_supervised_stdout_capture scanned_known_hosts "" run_quiet_ssh_keyscan -H "${repo_host}" || true
		fi
		[ -n "${scanned_known_hosts}" ] || {
			echo "Could not determine repo host key for ${repo_host} from ${repo_url}" >&2
			return 1
		}
		printf '%s\n' "${scanned_known_hosts}" >"${known_hosts_file}"
		chmod 600 "${known_hosts_file}"
	fi

	printf '%s\n' "${known_hosts_file}"
}

build_repo_git_ssh_command_for_url() {
	local repo_url="$1" known_hosts_file="" git_ssh_command="" key_path=""
	local -a repo_ssh_key_paths=()

	known_hosts_file="$(ensure_repo_known_hosts_file_for_url "${repo_url}")" || return 1

	printf -v git_ssh_command \
		'ssh -F %q -o GlobalKnownHostsFile=%q -o UserKnownHostsFile=%q -o StrictHostKeyChecking=yes' \
		"${SSH_NULL_CONFIG_FILE}" \
		"${SSH_NULL_KNOWN_HOSTS_FILE}" \
		"${known_hosts_file}"

	IFS=':' read -r -a repo_ssh_key_paths <<<"${REPO_SSH_KEY_PATHS}"
	for key_path in "${repo_ssh_key_paths[@]}"; do
		[ -n "${key_path}" ] || continue
		if [ ! -f "${key_path}" ]; then
			echo "Configured repository SSH identity does not exist: ${key_path}" >&2
			return 1
		fi
		printf -v git_ssh_command '%s -i %q -o IdentitiesOnly=yes' \
			"${git_ssh_command}" \
			"${key_path}"
	done

	printf '%s\n' "${git_ssh_command}"
}

run_repo_sync_action() {
	resolve_repo_root
	[ "${REPO_ROOT_MANAGED}" -eq 1 ] || die "repo sync requires a managed repository path"
	[ -n "${REPO_URL}" ] || die "repo sync requires NIXBOT_REPO_URL"

	acquire_repo_root_lock
	ensure_repo_root_exists
	reconcile_managed_repo_origin
	ensure_clean_repo_root
	sync_managed_repo_root
	release_repo_root_lock

	git -C "${REPO_ROOT}" rev-parse HEAD
}

ssh_host_from_target() {
	local target="$1"

	target="${target##*@}"
	target="${target#\[}"
	target="${target%\]}"
	printf '%s\n' "${target}"
}

format_ssh_connect_target() {
	local target="$1" user_prefix="" host_only=""

	if [[ "${target}" == *@* ]]; then
		user_prefix="${target%@*}@"
	fi
	host_only="$(ssh_host_from_target "${target}")"
	printf '%s%s\n' "${user_prefix}" "${host_only}"
}

format_ssh_forward_target() {
	local target="$1" port="${2:-22}" host_only=""

	host_only="$(ssh_host_from_target "${target}")"
	if [[ "${host_only}" == *:* ]]; then
		host_only="[${host_only}]"
	fi
	printf '%s:%s\n' "${host_only}" "${port}"
}

is_ip_address() {
	local value="$1"

	case "${value}" in
	*:*) return 0 ;;
	[0-9]*.[0-9]*.[0-9]*.[0-9]*) return 0 ;;
	*) return 1 ;;
	esac
}

resolve_identifier_addresses() {
	local identifier="$1" host_only="" addr=""

	[ -n "${identifier}" ] || return 0
	host_only="$(ssh_host_from_target "${identifier}")"
	[ -n "${host_only}" ] || return 0

	if is_ip_address "${host_only}"; then
		printf '%s\n' "${host_only}"
	fi

	if ! command -v getent >/dev/null 2>&1; then
		return 0
	fi

	while read -r addr _; do
		[ -n "${addr}" ] || continue
		printf '%s\n' "${addr}"
	done < <(getent ahosts "${host_only}" 2>/dev/null || true)
}

local_host_matches_identifier() {
	local identifier="$1" host_only="" alias="" addr=""

	[ -n "${identifier}" ] || return 1
	host_only="$(ssh_host_from_target "${identifier}")"

	for alias in "${CURRENT_HOST_ALIASES[@]}"; do
		[ -n "${alias}" ] || continue
		if [ "${host_only}" = "${alias}" ] || [ "${host_only%%.*}" = "${alias}" ]; then
			return 0
		fi
	done

	while IFS= read -r addr; do
		[ -n "${addr}" ] || continue
		if array_contains "${addr}" "${CURRENT_HOST_ADDRESSES[@]}"; then
			return 0
		fi
	done < <(resolve_identifier_addresses "${identifier}")

	return 1
}

should_use_local_self_target() {
	case "${NIXBOT_LOCAL_SELF_TARGET_MODE}" in
	on | true | 1 | yes)
		return 0
		;;
	off | false | 0 | no)
		return 1
		;;
	auto)
		return 0
		;;
	*)
		die "Unsupported NIXBOT_LOCAL_SELF_TARGET value: ${NIXBOT_LOCAL_SELF_TARGET_MODE}"
		;;
	esac
}

can_execute_self_target_locally_as_deploy_user() {
	local deploy_user="$1"

	[ -n "${deploy_user}" ] || return 1
	[ "$(id -u)" -eq 0 ] || [ "$(id -un)" = "${deploy_user}" ]
}

self_target_notice_emitted() {
	local notice_key="$1"

	line_state_contains "self-target-notices.keys" "${notice_key}" SELF_TARGET_NOTICE_KEYS
}

mark_self_target_notice_emitted() {
	local notice_key="$1"

	line_state_mark "self-target-notices.keys" "${notice_key}" SELF_TARGET_NOTICE_KEYS
}

emit_self_target_notice_once() {
	local notice_key="$1" notice_message="$2"

	if line_state_mark_new "self-target-notices.keys" "${notice_key}" SELF_TARGET_NOTICE_KEYS; then
		echo "${notice_message}" >&2
	fi
}

mark_bootstrap_ready() {
	local node="$1"

	line_state_mark "bootstrap-ready.nodes" "${node}" BOOTSTRAP_READY_NODES
}

is_bootstrap_ready() {
	local node="$1"

	line_state_contains "bootstrap-ready.nodes" "${node}" BOOTSTRAP_READY_NODES
}

mark_primary_ready() {
	local node="$1"

	line_state_mark "primary-ready.nodes" "${node}" PRIMARY_READY_NODES
}

clear_primary_ready() {
	local node="$1"

	[ -n "${node}" ] || return 0

	clear_control_master_socket "${node}" primary
	clear_control_master_socket "${node}" bootstrap
	line_state_clear "primary-ready.nodes" "${node}" PRIMARY_READY_NODES
}

is_primary_ready() {
	local node="$1"

	line_state_contains "primary-ready.nodes" "${node}" PRIMARY_READY_NODES
}

check_bootstrap_via_forced_command() {
	local node="$1" ssh_target="$2"
	local -a ssh_opts=("${@:3}") check_ssh_opts=() check_remote_cmd=()
	local check_output="" check_key_file="" remote_config_path=""
	local i="" opt="" skip_next=0 use_override_key=0

	# Forced-command ingress may require a key different from the deploy key.
	if [ -n "${NIXBOT_CI_KEY_PATH_OVERRIDE}" ]; then
		ensure_tmp_dir
		if ! check_key_file="$(resolve_runtime_key_file "${NIXBOT_CI_KEY_PATH_OVERRIDE}" 1)"; then
			return 1
		fi
		if [ ! -f "${check_key_file}" ]; then
			echo "Forced-command key file not found: ${NIXBOT_CI_KEY_PATH_OVERRIDE} (resolved: ${check_key_file})" >&2
			return 1
		fi
		use_override_key=1
	fi

	if [ "${use_override_key}" -eq 1 ]; then
		for ((i = 0; i < ${#ssh_opts[@]}; i++)); do
			if [ "${skip_next}" -eq 1 ]; then
				skip_next=0
				continue
			fi
			opt="${ssh_opts[$i]}"
			case "${opt}" in
			-i)
				skip_next=1
				continue
				;;
			-o)
				if [ $((i + 1)) -lt ${#ssh_opts[@]} ] && [[ "${ssh_opts[$((i + 1))]}" = IdentitiesOnly=* ]]; then
					skip_next=1
					continue
				fi
				check_ssh_opts+=("${opt}")
				if [ $((i + 1)) -lt ${#ssh_opts[@]} ]; then
					check_ssh_opts+=("${ssh_opts[$((i + 1))]}")
					skip_next=1
				fi
				;;
			-oIdentitiesOnly=* | IdentitiesOnly=*)
				continue
				;;
			*)
				check_ssh_opts+=("${opt}")
				;;
			esac
		done
		check_ssh_opts=(-i "${check_key_file}" -o IdentitiesOnly=yes "${check_ssh_opts[@]}")
	else
		check_ssh_opts=("${ssh_opts[@]}")
	fi

	check_remote_cmd=("${REMOTE_NIXBOT_DEPLOY_SCRIPT}" check-bootstrap)
	if [ -n "${SHA}" ]; then
		check_remote_cmd+=(--sha "${SHA}")
	fi
	check_remote_cmd+=(--hosts "${node}")
	if [ -n "${NIXBOT_CONFIG_PATH}" ]; then
		if [[ "${NIXBOT_CONFIG_PATH}" != /* ]]; then
			remote_config_path="${NIXBOT_CONFIG_PATH}"
		elif remote_config_path="$(repo_relative_path "${NIXBOT_CONFIG_PATH}" "${REPO_WORKTREE_ROOT}")"; then
			:
		elif remote_config_path="$(repo_relative_path "${NIXBOT_CONFIG_PATH}" "${REPO_ROOT}")"; then
			:
		else
			echo "Cannot forward absolute config path for bootstrap check: ${NIXBOT_CONFIG_PATH}" >&2
			return 1
		fi
		check_remote_cmd+=(--config "${remote_config_path}")
	fi

	if retry_transport_capture \
		check_output \
		"Bootstrap check for ${node}" \
		"" \
		ssh \
		"${check_ssh_opts[@]}" \
		"${ssh_target}" \
		"${check_remote_cmd[@]}"; then
		echo "==> Bootstrap check validated remote nixbot access for ${node}"
		return 0
	fi

	if [[ "${check_output}" == *"Unsupported action: check-bootstrap"* ]] || [[ "${check_output}" == *"invalid action"* ]]; then
		echo "==> Remote bootstrap check entrypoint is on an older revision (no check-bootstrap action); treating auth as valid for ${node}"
		return 0
	fi

	echo "==> Bootstrap check failed for ${node}; continuing with bootstrap injection fallback" >&2
	printf '%s\n' "${check_output}" >&2
	return 1
}

inject_bootstrap_nixbot_key() {
	local node="$1" bootstrap_ssh_target="$2" bootstrap_nixbot_key_path="$3"
	local -a bootstrap_ssh_opts=("${@:4}")
	local bootstrap_key_file="" bootstrap_pub_file="" remote_tmp="" expected_bootstrap_fpr="" remote_check_rc=0
	local bootstrap_dest="${REMOTE_NIXBOT_PRIMARY_KEY}" bootstrap_legacy_dest="${REMOTE_NIXBOT_LEGACY_KEY}"

	if [ -z "${bootstrap_nixbot_key_path}" ]; then
		return
	fi

	ensure_tmp_dir
	if ! bootstrap_key_file="$(resolve_runtime_key_file "${bootstrap_nixbot_key_path}")"; then
		return 1
	fi
	if [ ! -f "${bootstrap_key_file}" ]; then
		echo "Bootstrap nixbot key not found for ${node}: ${bootstrap_nixbot_key_path} (resolved: ${bootstrap_key_file})" >&2
		return 1
	fi

	if [ "${DRY_RUN}" -eq 1 ]; then
		echo "DRY: would inject bootstrap nixbot key ${bootstrap_key_file} -> ${bootstrap_ssh_target}:${bootstrap_dest}"
		return
	fi

	expected_bootstrap_fpr="$(ssh-keygen -lf "${bootstrap_key_file}" 2>/dev/null | tr -s ' ' | cut -d ' ' -f2)"
	if [ -z "${expected_bootstrap_fpr}" ]; then
		echo "Unable to compute bootstrap key fingerprint from ${bootstrap_key_file}" >&2
		return 1
	fi
	bootstrap_pub_file="$(mktemp "${NIXBOT_TMP_DIR}/nixbot-bootstrap-pub.${node}.XXXXXX")"
	if ! ssh-keygen -y -f "${bootstrap_key_file}" >"${bootstrap_pub_file}"; then
		echo "Unable to derive bootstrap public key for ${node}: ${bootstrap_nixbot_key_path}" >&2
		rm -f "${bootstrap_pub_file}"
		return 1
	fi

	# shellcheck disable=SC2016
	if target_file_matches_expected_value \
		0 \
		"${bootstrap_ssh_target}" \
		"${bootstrap_dest}" \
		"${expected_bootstrap_fpr}" \
		'ssh-keygen -lf "$DEST" | tr -s " " | cut -d " " -f2' \
		0 \
		"${bootstrap_ssh_opts[@]}" >/dev/null 2>&1; then
		echo "==> Skipping bootstrap nixbot key for ${node}; matching key already present on target"
		if ! ensure_bootstrap_nixbot_authorized_key "${node}" "${bootstrap_ssh_target}" "${bootstrap_pub_file}" "${bootstrap_ssh_opts[@]}"; then
			rm -f "${bootstrap_pub_file}"
			return 1
		fi
		rm -f "${bootstrap_pub_file}"
		return
	else
		remote_check_rc="$?"
		if [ "${remote_check_rc}" -eq 255 ]; then
			echo "Unable to verify bootstrap key for ${node}; bootstrap target ${bootstrap_ssh_target} is unreachable" >&2
			rm -f "${bootstrap_pub_file}"
			return 1
		fi
	fi

	echo "==> Injecting bootstrap nixbot key for ${node}"
	# shellcheck disable=SC2016
	if ! install_local_file_via_target \
		"${node}" \
		"bootstrap key" \
		0 \
		"${bootstrap_ssh_target}" \
		"${bootstrap_key_file}" \
		"${REMOTE_BOOTSTRAP_KEY_TMP_PREFIX}" \
		"${bootstrap_dest}" \
		"${REMOTE_NIXBOT_SSH_DIR}" \
		"0700" \
		"0400" \
		'if sudo test -f "${remote_dest}"; then sudo install -m 0400 "${remote_dest}" "${bootstrap_legacy_dest}"; fi' \
		'if sudo id -u nixbot >/dev/null 2>&1; then sudo chown -R nixbot:nixbot '"${REMOTE_NIXBOT_SSH_DIR}"'; fi' \
		"bootstrap_legacy_dest='${bootstrap_legacy_dest}'" \
		0 \
		"${bootstrap_ssh_opts[@]}"; then
		rm -f "${bootstrap_pub_file}"
		return 1
	fi
	if ! ensure_bootstrap_nixbot_authorized_key "${node}" "${bootstrap_ssh_target}" "${bootstrap_pub_file}" "${bootstrap_ssh_opts[@]}"; then
		rm -f "${bootstrap_pub_file}"
		return 1
	fi
	rm -f "${bootstrap_pub_file}"
}

ensure_bootstrap_nixbot_authorized_key() {
	local node="$1" bootstrap_ssh_target="$2" bootstrap_pub_file="$3"
	local -a bootstrap_ssh_opts=("${@:4}")

	# shellcheck disable=SC2016
	if ! ssh "${bootstrap_ssh_opts[@]}" "${bootstrap_ssh_target}" \
		"authorized_keys_path='${REMOTE_NIXBOT_AUTHORIZED_KEYS}'" '
set -euo pipefail
public_key="$(cat)"
if sudo test -f "${authorized_keys_path}" && sudo grep -qxF "${public_key}" "${authorized_keys_path}"; then
	exit 0
fi
tmp="$(mktemp)"
trap '\''rm -f "${tmp}"'\'' EXIT
if sudo test -f "${authorized_keys_path}"; then
	sudo cat "${authorized_keys_path}" >"${tmp}"
fi
printf "%s\n" "${public_key}" >>"${tmp}"
sudo install -D -m 0444 -o root -g root "${tmp}" "${authorized_keys_path}"
' <"${bootstrap_pub_file}"; then
		echo "Unable to ensure bootstrap nixbot authorized key for ${node}" >&2
		return 1
	fi
}

_remote_install_managed_file() {
	local remote_base="$1" remote_tmp="$2" remote_dest="$3" remote_dir="$4"
	local remote_dir_mode="$5" remote_file_mode="$6"
	local before_install_cmd="${7:-}" after_install_cmd="${8:-}" extra_vars="${9:-}"
	local remote_runtime_path="/run/wrappers/bin:/run/current-system/sw/bin"

	if [ -n "${extra_vars}" ]; then
		eval "${extra_vars}"
	fi

	export PATH="${remote_runtime_path}${PATH:+:${PATH}}"
	if ! command -v sudo >/dev/null 2>&1; then
		echo "sudo is required to install ${remote_dest}" >&2
		return 1
	fi

	sudo install -d -m 0755 "${remote_base}"
	sudo install -d -m "${remote_dir_mode}" "${remote_dir}"
	if [ -n "${before_install_cmd}" ]; then
		eval "${before_install_cmd}"
	fi
	sudo install -m "${remote_file_mode}" "${remote_tmp}" "${remote_dest}"
	rm -f "${remote_tmp}"
	if [ -n "${after_install_cmd}" ]; then
		eval "${after_install_cmd}"
	fi
	return 0
}

build_remote_install_file_cmd() {
	local remote_tmp="$1" remote_dest="$2" remote_dir="$3"
	local remote_dir_mode="$4" remote_file_mode="$5"
	local before_install_cmd="${6:-}" after_install_cmd="${7:-}" extra_vars="${8:-}"
	local invoke_cmd=""

	printf -v invoke_cmd '_remote_install_managed_file %q %q %q %q %q %q %q %q %q' \
		"${REMOTE_NIXBOT_BASE}" \
		"${remote_tmp}" \
		"${remote_dest}" \
		"${remote_dir}" \
		"${remote_dir_mode}" \
		"${remote_file_mode}" \
		"${before_install_cmd}" \
		"${after_install_cmd}" \
		"${extra_vars}"

	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_install_managed_file
}

_remote_check_file_value() {
	local remote_dest="$1" expected_value="$2" read_cmd="$3" sudo_cmd="$4"
	local current=""
	local remote_runtime_path="/run/wrappers/bin:/run/current-system/sw/bin"
	local remote_bin_dir="/run/current-system/sw/bin"
	local remote_sh="${remote_bin_dir}/sh"

	export PATH="${remote_runtime_path}${PATH:+:${PATH}}"
	if ! command -v sudo >/dev/null 2>&1; then
		echo "sudo is required to validate ${remote_dest}" >&2
		return 1
	fi

	current="$(
		DEST="${remote_dest}" \
			${sudo_cmd} env PATH="${remote_runtime_path}" DEST="${remote_dest}" "${remote_sh}" -c "${read_cmd}" \
			2>/dev/null || true
	)"
	[ "${current}" = "${expected_value}" ]
}

build_remote_file_value_check_cmd() {
	local remote_dest="$1" expected_value="$2" read_cmd="$3" ask_sudo_password="${4:-0}"
	local sudo_cmd="sudo -n" invoke_cmd=""

	if [ "${ask_sudo_password}" -eq 1 ]; then
		sudo_cmd="sudo"
	fi

	printf -v invoke_cmd '_remote_check_file_value %q %q %q %q' \
		"${remote_dest}" \
		"${expected_value}" \
		"${read_cmd}" \
		"${sudo_cmd}"

	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_check_file_value
}

run_target_command() {
	local local_exec="$1" ssh_target="$2" tty_mode="$3" target_cmd="$4"
	shift 4
	local -a ssh_opts=("$@")

	if [ "${local_exec}" -eq 1 ]; then
		bash -c "${target_cmd}"
	elif [ "${tty_mode}" -eq 1 ]; then
		run_tty_target_command "${ssh_target}" "${target_cmd}" "${ssh_opts[@]}"
	elif [ -n "${RUN_TARGET_COMMAND_TIMEOUT_SECS:-}" ]; then
		# Keep SSH and every ProxyCommand helper in timeout's process group so a
		# transport timeout cannot leave proxy hops behind to amplify retries.
		timeout "${RUN_TARGET_COMMAND_TIMEOUT_SECS}s" ssh "${ssh_opts[@]}" "${ssh_target}" "${target_cmd}"
	else
		# shellcheck disable=SC2029
		ssh "${ssh_opts[@]}" "${ssh_target}" "${target_cmd}"
	fi
}

acquire_tty_ssh_lock() {
	ensure_tmp_dir

	while ! mkdir "${NIXBOT_TTY_LOCK_DIR}" 2>/dev/null; do
		sleep 0.1
	done
}

release_tty_ssh_lock() {
	[ -n "${NIXBOT_TTY_LOCK_DIR}" ] || return 0
	rm -rf "${NIXBOT_TTY_LOCK_DIR}" || true
}

run_tty_target_command() {
	local ssh_target="$1" target_cmd="$2" tty_stdin_path="" rc=0
	shift 2
	local -a ssh_opts=("$@")

	tty_stdin_path="$(resolve_ssh_tty_stdin_path)"
	if [ "${tty_stdin_path}" = "/dev/tty" ]; then
		acquire_tty_ssh_lock
	fi

	if ssh -tt "${ssh_opts[@]}" "${ssh_target}" "${target_cmd}" <"${tty_stdin_path}"; then
		rc=0
	else
		rc="$?"
	fi

	if [ "${tty_stdin_path}" = "/dev/tty" ]; then
		release_tty_ssh_lock
		restore_initial_tty_state
	fi

	return "${rc}"
}

transport_retry_backoff_seconds() {
	local attempt="$1"

	printf '%s\n' "$((NIXBOT_TRANSPORT_RETRY_DELAY_SECS * (attempt - 1)))"
}

sleep_for_retry_or_signal() {
	local seconds="$1" rc=0

	sleep "${seconds}" || rc="$?"
	if is_signal_exit_status "${rc}"; then
		return "${rc}"
	fi
	if cancel_requested; then
		return "${NIXBOT_CANCEL_EXIT_STATUS}"
	fi
	return 0
}

transport_status_is_retryable() {
	case "${1:-}" in
	124 | 255)
		return 0
		;;
	*)
		return 1
		;;
	esac
}

retry_transport_command() {
	local retry_label="$1" retry_hook="${2:-}"
	shift 2
	local attempt=1 rc=0 retry_sleep_secs=0

	while :; do
		if "$@"; then
			return 0
		else
			rc="$?"
		fi
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi

		if ! transport_status_is_retryable "${rc}" || [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			return "${rc}"
		fi

		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		echo "${retry_label} transport unavailable; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
		if [ -n "${retry_hook}" ]; then
			"${retry_hook}" || return "$?"
		fi
	done
}

retry_transport_capture() {
	# shellcheck disable=SC2034
	local -n rtc_output_out_ref="$1"
	local retry_label="$2" retry_hook="${3:-}"
	shift 3
	local attempt=1 rc=0 retry_sleep_secs=0 captured=""

	while :; do
		if run_supervised_combined_capture captured "$@"; then
			# shellcheck disable=SC2034
			rtc_output_out_ref="${captured}"
			return 0
		else
			rc="$?"
		fi
		# shellcheck disable=SC2034
		rtc_output_out_ref="${captured}"
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi

		if ! transport_status_is_retryable "${rc}" || [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			return "${rc}"
		fi

		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		echo "${retry_label} transport unavailable; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
		if [ -n "${retry_hook}" ]; then
			"${retry_hook}" || return "$?"
		fi
	done
}

retry_transport_stdout_capture() {
	# shellcheck disable=SC2034
	local -n rtsc_output_out_ref="$1"
	local retry_label="$2" retry_hook="${3:-}"
	shift 3
	local attempt=1 rc=0 retry_sleep_secs=0 captured=""

	while :; do
		if run_supervised_stdout_capture captured "" "$@"; then
			# shellcheck disable=SC2034
			rtsc_output_out_ref="${captured}"
			return 0
		else
			rc="$?"
		fi
		# shellcheck disable=SC2034
		rtsc_output_out_ref="${captured}"
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi

		if ! transport_status_is_retryable "${rc}" || [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			return "${rc}"
		fi

		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		echo "${retry_label} transport unavailable; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
		if [ -n "${retry_hook}" ]; then
			"${retry_hook}" || return "$?"
		fi
	done
}

resolve_target_command_user() {
	local local_exec="$1" ssh_target="$2"

	if [ "${local_exec}" -eq 1 ]; then
		id -un
	else
		printf '%s\n' "${ssh_target%%@*}"
	fi
}

resolve_target_sudo_policy() {
	local local_exec="$1" ssh_target="$2"
	local deploy_user="" ask_sudo_password=0 sudo_tty_mode=0

	deploy_user="$(resolve_target_command_user "${local_exec}" "${ssh_target}")"
	# nixbot deploys are noninteractive automation. Non-root users must have
	# passwordless sudo or fail fast; otherwise bootstrap fallback users can hang
	# the run at a remote sudo password prompt.
	ask_sudo_password=0

	# The TTY path is intentionally unreachable unless a future explicit
	# interactive mode enables sudo password prompting.
	if [ "${local_exec}" -eq 0 ] && [ "${ask_sudo_password}" -eq 1 ]; then
		sudo_tty_mode=1
	fi

	printf '%s\n%s\n%s\n' \
		"${deploy_user}" \
		"${ask_sudo_password}" \
		"${sudo_tty_mode}"
}

create_target_tmp_file() {
	local local_exec="$1" ssh_target="$2" tmp_prefix="$3"
	shift 3
	local -a ssh_opts=("$@")
	local resolved_tmp_prefix=""

	if [ "${local_exec}" -eq 1 ]; then
		if [[ "${tmp_prefix}" == /* ]]; then
			resolved_tmp_prefix="${tmp_prefix}"
		else
			resolved_tmp_prefix="$(tmp_runtime_dir_path target)/${tmp_prefix}"
		fi
		umask 077
		mktemp "${resolved_tmp_prefix}XXXXXX"
	else
		if [[ "${tmp_prefix}" == /* ]]; then
			resolved_tmp_prefix="${tmp_prefix}"
		else
			resolved_tmp_prefix="/tmp/nixbot-${tmp_prefix}"
		fi
		run_target_command \
			"${local_exec}" \
			"${ssh_target}" \
			0 \
			"umask 077; ${REMOTE_SYSTEM_BIN_DIR}/mktemp ${resolved_tmp_prefix}XXXXXX" \
			"${ssh_opts[@]}"
	fi
}

cleanup_target_tmp_file() {
	local local_exec="$1" ssh_target="$2" target_tmp="$3"
	shift 3
	local -a ssh_opts=("$@")

	[ -n "${target_tmp}" ] || return 0
	if [ "${local_exec}" -eq 1 ]; then
		rm -f "${target_tmp}" || true
	else
		run_target_command \
			"${local_exec}" \
			"${ssh_target}" \
			0 \
			"${REMOTE_SYSTEM_BIN_DIR}/rm -f '${target_tmp}'" \
			"${ssh_opts[@]}" >/dev/null 2>&1 || true
	fi
}

copy_local_file_to_target_tmp() {
	local local_exec="$1" local_file="$2" ssh_target="$3" target_tmp="$4"
	shift 4
	local -a ssh_opts=("$@")

	if [ "${local_exec}" -eq 1 ]; then
		cp "${local_file}" "${target_tmp}" && chmod 600 "${target_tmp}"
	else
		scp "${ssh_opts[@]}" "${local_file}" "${ssh_target}:${target_tmp}"
	fi
}

target_file_matches_expected_value() {
	local local_exec="$1" ssh_target="$2" remote_dest="$3"
	local expected_value="$4" read_cmd="$5" using_bootstrap_fallback="${6:-0}"
	shift 6
	local -a ssh_opts=("$@") sudo_policy=()
	local check_cmd="" ask_sudo_password=0 tty_mode=0 rc=0

	mapfile -t sudo_policy < <(resolve_target_sudo_policy "${local_exec}" "${ssh_target}" "${using_bootstrap_fallback}")
	ask_sudo_password="${sudo_policy[1]:-0}"
	tty_mode="${sudo_policy[2]:-0}"
	check_cmd="$(build_remote_file_value_check_cmd "${remote_dest}" "${expected_value}" "${read_cmd}" "${ask_sudo_password}")"
	if retry_transport_command \
		"Remote file validation for ${remote_dest} on ${ssh_target}" \
		refresh_prepared_primary_target \
		run_target_command \
		"${local_exec}" \
		"${ssh_target}" \
		"${tty_mode}" \
		"${check_cmd}" \
		"${ssh_opts[@]}"; then
		return 0
	else
		rc="$?"
	fi
	return "${rc}"
}

install_local_file_via_target() {
	local node="$1" install_label="$2" local_exec="$3" ssh_target="$4"
	local local_file="$5" tmp_prefix="$6" remote_dest="$7" remote_dir="$8"
	local remote_dir_mode="$9" remote_file_mode="${10}"
	local before_install_cmd="${11:-}" after_install_cmd="${12:-}" extra_vars="${13:-}"
	local using_bootstrap_fallback="${14:-0}"
	shift 14
	local -a ssh_opts=("$@") sudo_policy=()
	local target_tmp="" install_cmd="" tty_mode=0

	if ! retry_transport_stdout_capture \
		target_tmp \
		"Remote temp allocation for ${install_label} on ${node} (${ssh_target})" \
		refresh_prepared_primary_target \
		create_target_tmp_file \
		"${local_exec}" \
		"${ssh_target}" \
		"${tmp_prefix}" \
		"${ssh_opts[@]}"; then
		target_tmp=""
	fi
	if [ -z "${target_tmp}" ]; then
		echo "Failed to allocate remote temporary file for ${install_label} on ${node} (${ssh_target})" >&2
		return 1
	fi

	if ! retry_transport_command \
		"Copying ${install_label} to ${node} (${ssh_target})" \
		refresh_prepared_primary_target \
		copy_local_file_to_target_tmp \
		"${local_exec}" \
		"${local_file}" \
		"${ssh_target}" \
		"${target_tmp}" \
		"${ssh_opts[@]}"; then
		cleanup_target_tmp_file "${local_exec}" "${ssh_target}" "${target_tmp}" "${ssh_opts[@]}"
		return 1
	fi

	install_cmd="$(build_remote_install_file_cmd \
		"${target_tmp}" \
		"${remote_dest}" \
		"${remote_dir}" \
		"${remote_dir_mode}" \
		"${remote_file_mode}" \
		"${before_install_cmd}" \
		"${after_install_cmd}" \
		"${extra_vars}")"

	mapfile -t sudo_policy < <(resolve_target_sudo_policy "${local_exec}" "${ssh_target}" "${using_bootstrap_fallback}")
	tty_mode="${sudo_policy[2]:-0}"
	if ! retry_transport_command \
		"Installing ${install_label} on ${node} (${ssh_target})" \
		refresh_prepared_primary_target \
		run_target_command \
		"${local_exec}" \
		"${ssh_target}" \
		"${tty_mode}" \
		"${install_cmd}" \
		"${ssh_opts[@]}"; then
		cleanup_target_tmp_file "${local_exec}" "${ssh_target}" "${target_tmp}" "${ssh_opts[@]}"
		return 1
	fi
}

init_known_hosts_ssh_context() {
	local batch_mode="$1" known_hosts_file="$2"
	# shellcheck disable=SC2178
	local -n ikhsc_ssh_opts_out_ref="$3" ikhsc_nix_sshopts_out_ref="$4"
	local host_key_check="${5:-yes}"

	ikhsc_ssh_opts_out_ref=(
		-F "${SSH_NULL_CONFIG_FILE}"
		-o "ConnectTimeout=${NIXBOT_SSH_CONNECT_TIMEOUT_SECS}"
		-o ConnectionAttempts=1
		-o "ServerAliveInterval=${NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS}"
		-o "ServerAliveCountMax=${NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX}"
		-o LogLevel=ERROR
		-o "GlobalKnownHostsFile=${SSH_NULL_KNOWN_HOSTS_FILE}"
		-o "UserKnownHostsFile=${known_hosts_file}"
		-o "StrictHostKeyChecking=${host_key_check}"
	)
	ikhsc_nix_sshopts_out_ref="-F ${SSH_NULL_CONFIG_FILE} -o ConnectTimeout=${NIXBOT_SSH_CONNECT_TIMEOUT_SECS} -o ConnectionAttempts=1 -o ServerAliveInterval=${NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS} -o ServerAliveCountMax=${NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX} -o LogLevel=ERROR -o GlobalKnownHostsFile=${SSH_NULL_KNOWN_HOSTS_FILE} -o UserKnownHostsFile=${known_hosts_file} -o StrictHostKeyChecking=${host_key_check}"

	if [ "${batch_mode}" -eq 1 ]; then
		ikhsc_ssh_opts_out_ref=(-o BatchMode=yes "${ikhsc_ssh_opts_out_ref[@]}")
		ikhsc_nix_sshopts_out_ref="-o BatchMode=yes ${ikhsc_nix_sshopts_out_ref}"
	fi
}

control_master_socket_path() {
	local node="$1" role="$2" safe_node=""

	safe_node="$(printf '%s' "${node}-${role}" | tr -c 'a-zA-Z0-9._-' '_')"
	printf '%s/cm-%s\n' "${TMP_SSH_DIR}" "${safe_node}"
}

clear_control_master_socket() {
	local node="$1" role="$2" control_path="" pid=""
	local -a control_master_pids=()

	[ -n "${node}" ] || return 0
	[ -n "${role}" ] || return 0
	[ -n "${TMP_SSH_DIR:-}" ] || return 0
	[ -d "${TMP_SSH_DIR}" ] || return 0

	control_path="$(control_master_socket_path "${node}" "${role}")"
	while read -r pid; do
		[ -n "${pid}" ] || continue
		if control_master_process_uses_socket "${pid}" "${control_path}"; then
			control_master_pids+=("${pid}")
		fi
	done < <(pgrep -x ssh 2>/dev/null || true)

	for pid in "${control_master_pids[@]}"; do
		terminate_pid_tree "${pid}" TERM
	done
	if [ "${#control_master_pids[@]}" -gt 0 ]; then
		sleep 0.1 || true
	fi
	for pid in "${control_master_pids[@]}"; do
		kill -0 "${pid}" 2>/dev/null || continue
		terminate_pid_tree "${pid}" KILL
	done
	rm -f "${control_path}" || true
}

control_master_process_uses_socket() {
	local pid="$1" control_path="$2" arg=""

	[ -r "/proc/${pid}/cmdline" ] || return 1
	while IFS= read -r -d '' arg; do
		case "${arg}" in
		"ControlPath=${control_path}" | "-oControlPath=${control_path}")
			return 0
			;;
		esac
	done <"/proc/${pid}/cmdline"
	return 1
}

apply_control_master_to_ssh_context() {
	local node="$1" role="$2"
	# shellcheck disable=SC2178
	local -n acmtsc_ssh_opts_inout_ref="$3" acmtsc_nix_sshopts_inout_ref="$4"
	local control_path=""

	ensure_tmp_dir
	control_path="$(control_master_socket_path "${node}" "${role}")"

	acmtsc_ssh_opts_inout_ref+=(
		-o ControlMaster=auto
		-o "ControlPath=${control_path}"
		-o "ControlPersist=${NIXBOT_CONTROL_PERSIST_SECS}"
	)
	acmtsc_nix_sshopts_inout_ref="${acmtsc_nix_sshopts_inout_ref:+${acmtsc_nix_sshopts_inout_ref} }-o ControlMaster=auto -o ControlPath=${control_path} -o ControlPersist=${NIXBOT_CONTROL_PERSIST_SECS}"
}

apply_port_to_ssh_context() {
	local port="$1"
	# shellcheck disable=SC2178
	local -n aptsc_ssh_opts_inout_ref="$2" aptsc_nix_sshopts_inout_ref="$3"

	[ -n "${port}" ] || return 0

	aptsc_ssh_opts_inout_ref=(-o "Port=${port}" "${aptsc_ssh_opts_inout_ref[@]}")
	if [ -n "${aptsc_nix_sshopts_inout_ref}" ]; then
		aptsc_nix_sshopts_inout_ref="-o Port=${port} ${aptsc_nix_sshopts_inout_ref}"
	else
		aptsc_nix_sshopts_inout_ref="-o Port=${port}"
	fi
}

apply_identity_to_ssh_context() {
	local key_file="$1"
	# shellcheck disable=SC2178
	local -n aitsc_ssh_opts_inout_ref="$2" aitsc_nix_sshopts_inout_ref="$3"

	aitsc_ssh_opts_inout_ref=(-i "${key_file}" -o IdentitiesOnly=yes "${aitsc_ssh_opts_inout_ref[@]}")
	if [ -n "${aitsc_nix_sshopts_inout_ref}" ]; then
		aitsc_nix_sshopts_inout_ref="-i ${key_file} -o IdentitiesOnly=yes ${aitsc_nix_sshopts_inout_ref}"
	else
		aitsc_nix_sshopts_inout_ref="-i ${key_file} -o IdentitiesOnly=yes"
	fi
}

resolve_ssh_identity_file() {
	local key_path="$1" label="$2" require_age="${3:-0}"
	local resolved_key_file=""

	[ -n "${key_path}" ] || return 0

	ensure_tmp_dir
	if ! resolved_key_file="$(resolve_runtime_key_file "${key_path}" "${require_age}")"; then
		return 1
	fi
	if [ ! -f "${resolved_key_file}" ]; then
		echo "${label} file not found: ${key_path} (resolved: ${resolved_key_file})" >&2
		return 1
	fi

	printf '%s\n' "${resolved_key_file}"
}

prepare_host_ssh_contexts() {
	local node="$1" host="$2" known_hosts="$3"
	# shellcheck disable=SC2178
	local -n phsc_host_ssh_opts_out_ref="$4"
	# shellcheck disable=SC2178
	local -n phsc_host_nix_sshopts_out_ref="$5"
	# shellcheck disable=SC2178,SC2034
	local -n phsc_bootstrap_ssh_opts_out_ref="$6"
	# shellcheck disable=SC2178,SC2034
	local -n phsc_bootstrap_nix_sshopts_out_ref="$7"
	local proxy_chain="${8:-}" proxy_command="${9:-}"
	local known_hosts_file=""

	# shellcheck disable=SC2034
	phsc_host_ssh_opts_out_ref=()
	# shellcheck disable=SC2034
	phsc_host_nix_sshopts_out_ref=""
	# shellcheck disable=SC2034
	phsc_bootstrap_ssh_opts_out_ref=()
	# shellcheck disable=SC2034
	phsc_bootstrap_nix_sshopts_out_ref=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		return 0
	fi

	ensure_tmp_dir
	known_hosts_file="$(ensure_known_hosts_file "${node}" "${known_hosts}")"
	# When there is a proxy chain, the target host is not directly reachable
	# from here — its host key will be scanned later through the proxy in
	# prepare_deploy_context.  Scan it now only when there is no proxy.
	if [ -z "${proxy_chain}" ] && [ -z "${proxy_command}" ]; then
		ensure_known_host "${host}" "${known_hosts}" "${known_hosts_file}"
	fi
	# Scan all directly-reachable intermediate hops.
	if [ -n "${proxy_chain}" ]; then
		local -a _chain_hops=()
		local hop_json="" hop_target="" hop_proxy_command=""
		while IFS= read -r hop_json; do
			[ -n "${hop_json}" ] || continue
			_chain_hops+=("${hop_json}")
		done <<<"${proxy_chain}"
		# The first hop is directly reachable; subsequent hops are behind proxies
		# and will be scanned through the proxy scripts built in prepare_deploy_context.
		if [ "${#_chain_hops[@]}" -gt 0 ]; then
			{
				read -r hop_target
				read -r hop_proxy_command
			} < <(jq -r '[.target, (.proxyCommand // "")] | .[]' <<<"${_chain_hops[0]}")
			if [ -z "${hop_proxy_command}" ]; then
				ensure_known_host "${hop_target}" "${known_hosts}" "${known_hosts_file}"
			fi
		fi
	fi
	# When the target is behind a proxy, ssh-keyscan cannot reach it
	# (it has no ProxyCommand support).  Use accept-new so the host key
	# is recorded on first contact — same trust model as the proxy scripts.
	# accept-new still rejects CHANGED keys (MITM protection).
	local host_key_check="yes"
	if [ -n "${proxy_chain}" ] || [ -n "${proxy_command}" ]; then
		host_key_check="accept-new"
	fi
	init_known_hosts_ssh_context 1 "${known_hosts_file}" phsc_host_ssh_opts_out_ref phsc_host_nix_sshopts_out_ref "${host_key_check}"
	init_known_hosts_ssh_context 0 "${known_hosts_file}" phsc_bootstrap_ssh_opts_out_ref phsc_bootstrap_nix_sshopts_out_ref "${host_key_check}"
	apply_control_master_to_ssh_context "${node}" primary phsc_host_ssh_opts_out_ref phsc_host_nix_sshopts_out_ref
	apply_control_master_to_ssh_context "${node}" bootstrap phsc_bootstrap_ssh_opts_out_ref phsc_bootstrap_nix_sshopts_out_ref
}

expand_proxy_command_template() {
	local template="$1" host="$2" port="$3"
	local expanded="${template}"
	expanded="${expanded//%h/${host}}"
	expanded="${expanded//%p/${port}}"
	printf '%s\n' "${expanded}"
}

write_static_proxy_command_script() {
	local script_path="$1" proxy_command="$2" host="$3" port="$4"
	local expanded_proxy_command=""

	expanded_proxy_command="$(expand_proxy_command_template "${proxy_command}" "${host}" "${port}")"
	{
		printf '%s\n' '#!/usr/bin/env bash'
		printf '%s\n' 'set -Eeuo pipefail'
		printf 'proxy_command=%q\n' "${expanded_proxy_command}"
		cat <<'EOF'
exec bash -c "${proxy_command}"
EOF
	} >"${script_path}"
	chmod +x "${script_path}"
}

write_proxy_command_script() {
	local script_path="$1" known_hosts_file="$2" forward_target="$3" connect_target="$4"
	local connect_port="$5" previous_proxy_script="$6" identity_file="${7:-}"

	{
		printf '%s\n' '#!/usr/bin/env bash'
		printf '%s\n' 'set -Eeuo pipefail'
		printf 'known_hosts_file=%q\n' "${known_hosts_file}"
		printf 'forward_target=%q\n' "${forward_target}"
		printf 'connect_target=%q\n' "${connect_target}"
		printf 'connect_port=%q\n' "${connect_port}"
		printf 'previous_proxy_script=%q\n' "${previous_proxy_script}"
		printf 'identity_file=%q\n' "${identity_file}"
		printf 'connect_timeout=%q\n' "${NIXBOT_SSH_CONNECT_TIMEOUT_SECS}"
		printf 'server_alive_interval=%q\n' "${NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS}"
		printf 'server_alive_count_max=%q\n' "${NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX}"
		cat <<'EOF'
cmd=(ssh -F /dev/null -o BatchMode=yes -o LogLevel=ERROR -o "ConnectTimeout=${connect_timeout}" -o ConnectionAttempts=1 -o "ServerAliveInterval=${server_alive_interval}" -o "ServerAliveCountMax=${server_alive_count_max}" -o "GlobalKnownHostsFile=/dev/null" -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=${known_hosts_file}")
if [ -n "${identity_file}" ]; then
  cmd+=(-i "${identity_file}" -o IdentitiesOnly=yes)
fi
if [ -n "${previous_proxy_script}" ]; then
  cmd+=(-o "ProxyCommand=${previous_proxy_script}")
fi
if [ -n "${connect_port}" ]; then
  cmd+=(-o "Port=${connect_port}")
fi
cmd+=(-W "${forward_target}" "${connect_target}")
exec "${cmd[@]}"
EOF
	} >"${script_path}"
	chmod +x "${script_path}"
}

apply_proxy_chain_to_ssh_contexts() {
	local node="$1" host="$2" target_port="$3" proxy_chain="$4"
	# shellcheck disable=SC2178
	local -n apctsc_host_ssh_opts_out_ref="$5" apctsc_host_nix_sshopts_out_ref="$6"
	# shellcheck disable=SC2178,SC2034
	local -n apctsc_bootstrap_ssh_opts_out_ref="$7" apctsc_bootstrap_nix_sshopts_out_ref="$8"
	local safe_node="" proxy_known_hosts_file=""
	local -a chain_hops=()
	local hop_json="" prev_script="" proxy_script="" proxy_cmd=""
	local i=0 fwd_host="" fwd_port=22
	local hop_target="" _hop_port="" hop_connect_target="" hop_connect_port="" hop_key_path="" hop_key_file=""
	local hop_proxy_command="" hop_direct_proxy_script="" hop_previous_proxy_script=""

	[ -n "${proxy_chain}" ] || return 0

	ensure_tmp_dir

	# ProxyJump spawns a separate SSH process that does NOT inherit our custom
	# known-hosts isolation, so it can fall back to the ambient machine-level SSH
	# trust store and fail with "REMOTE HOST IDENTIFICATION HAS CHANGED" on
	# fresh/reinstalled hosts.
	# Use ProxyCommand instead so we can pass the known_hosts file through.
	# The proxy host key was already scanned into the node's known_hosts file
	# by prepare_host_ssh_contexts above.
	safe_node="$(tr -c 'a-zA-Z0-9._-' '_' <<<"${node}")"
	proxy_known_hosts_file="${TMP_SSH_DIR}/${NODE_KNOWN_HOSTS_PREFIX}.${safe_node}"

	while IFS= read -r hop_json; do
		[ -n "${hop_json}" ] || continue
		chain_hops+=("${hop_json}")
	done <<<"${proxy_chain}"

	for ((i = 0; i < ${#chain_hops[@]}; i++)); do
		hop_json="${chain_hops[i]}"
		proxy_script="${TMP_SSH_DIR}/proxy-${safe_node}-${i}.sh"
		{
			read -r hop_target
			read -r _hop_port
			read -r hop_connect_target
			read -r hop_connect_port
			read -r hop_key_path
			read -r hop_proxy_command
		} < <(jq -r '[.target, (.port // "22"), .connectTarget, (.connectPort // .port // "22"), (.keyPath // ""), (.proxyCommand // "")] | .[]' <<<"${hop_json}")
		if [ "${i}" -lt "$((${#chain_hops[@]} - 1))" ]; then
			fwd_host="$(jq -r '.target' <<<"${chain_hops[i + 1]}")"
			fwd_port="$(jq -r '(.port // "22")' <<<"${chain_hops[i + 1]}")"
		else
			fwd_host="${host}"
			fwd_port="${target_port}"
		fi

		hop_key_file=""
		if [ -n "${hop_key_path}" ]; then
			if ! hop_key_file="$(resolve_ssh_identity_file "${hop_key_path}" "Proxy hop SSH key (${hop_target})" 0)"; then
				return 1
			fi
		fi

		hop_previous_proxy_script="${prev_script}"
		if [ -z "${hop_previous_proxy_script}" ] && [ -n "${hop_proxy_command}" ]; then
			hop_direct_proxy_script="${TMP_SSH_DIR}/proxy-${safe_node}-${i}-direct.sh"
			write_static_proxy_command_script \
				"${hop_direct_proxy_script}" \
				"${hop_proxy_command}" \
				"$(ssh_host_from_target "${hop_connect_target}")" \
				"${hop_connect_port}"
			hop_previous_proxy_script="${hop_direct_proxy_script}"
		fi

		write_proxy_command_script \
			"${proxy_script}" \
			"${proxy_known_hosts_file}" \
			"$(format_ssh_forward_target "${fwd_host}" "${fwd_port}")" \
			"$(format_ssh_connect_target "${hop_connect_target}")" \
			"${hop_connect_port}" \
			"${hop_previous_proxy_script}" \
			"${hop_key_file}"
		prev_script="${proxy_script}"
	done

	proxy_cmd="${prev_script}"
	apctsc_host_ssh_opts_out_ref+=(-o "ProxyCommand=${proxy_cmd}")
	apctsc_host_nix_sshopts_out_ref="${apctsc_host_nix_sshopts_out_ref:+${apctsc_host_nix_sshopts_out_ref} }-o ProxyCommand=${proxy_cmd}"
	apctsc_bootstrap_ssh_opts_out_ref+=(-o "ProxyCommand=${proxy_cmd}")
	apctsc_bootstrap_nix_sshopts_out_ref="${apctsc_bootstrap_nix_sshopts_out_ref:+${apctsc_bootstrap_nix_sshopts_out_ref} }-o ProxyCommand=${proxy_cmd}"
}

build_deploy_ssh_contexts() {
	local node="$1" host="$2" port="$3" bootstrap_port="$4" known_hosts="$5" proxy_chain="$6"
	local proxy_command="$7" key_path="$8" bootstrap_key_path="$9"
	# shellcheck disable=SC2178,SC2034
	local -n bdsc_host_ssh_opts_out_ref="${10}" bdsc_host_nix_sshopts_out_ref="${11}"
	# shellcheck disable=SC2178,SC2034
	local -n bdsc_bootstrap_ssh_opts_out_ref="${12}" bdsc_bootstrap_nix_sshopts_out_ref="${13}"
	local deploy_key_file="" bootstrap_key_file="" proxy_script=""

	prepare_host_ssh_contexts \
		"${node}" \
		"${host}" \
		"${known_hosts}" \
		bdsc_host_ssh_opts_out_ref \
		bdsc_host_nix_sshopts_out_ref \
		bdsc_bootstrap_ssh_opts_out_ref \
		bdsc_bootstrap_nix_sshopts_out_ref \
		"${proxy_chain}" \
		"${proxy_command}" || return 1

	apply_port_to_ssh_context "${port}" bdsc_host_ssh_opts_out_ref bdsc_host_nix_sshopts_out_ref
	apply_port_to_ssh_context "${bootstrap_port}" bdsc_bootstrap_ssh_opts_out_ref bdsc_bootstrap_nix_sshopts_out_ref

	if [ -n "${proxy_command}" ]; then
		proxy_script="${TMP_SSH_DIR}/proxy-$(tr -c 'a-zA-Z0-9._-' '_' <<<"${node}")-direct.sh"
		write_static_proxy_command_script "${proxy_script}" "${proxy_command}" "${host}" "${port}"
		bdsc_host_ssh_opts_out_ref+=(-o "ProxyCommand=${proxy_script}")
		bdsc_host_nix_sshopts_out_ref="${bdsc_host_nix_sshopts_out_ref:+${bdsc_host_nix_sshopts_out_ref} }-o ProxyCommand=${proxy_script}"
		bdsc_bootstrap_ssh_opts_out_ref+=(-o "ProxyCommand=${proxy_script}")
		bdsc_bootstrap_nix_sshopts_out_ref="${bdsc_bootstrap_nix_sshopts_out_ref:+${bdsc_bootstrap_nix_sshopts_out_ref} }-o ProxyCommand=${proxy_script}"
	fi

	apply_proxy_chain_to_ssh_contexts \
		"${node}" \
		"${host}" \
		"${port}" \
		"${proxy_chain}" \
		bdsc_host_ssh_opts_out_ref \
		bdsc_host_nix_sshopts_out_ref \
		bdsc_bootstrap_ssh_opts_out_ref \
		bdsc_bootstrap_nix_sshopts_out_ref || return 1

	if [ -n "${key_path}" ]; then
		if ! deploy_key_file="$(resolve_ssh_identity_file "${key_path}" "Deploy SSH key" 0)"; then
			return 1
		fi
		apply_identity_to_ssh_context "${deploy_key_file}" bdsc_host_ssh_opts_out_ref bdsc_host_nix_sshopts_out_ref
	fi

	if [ -n "${bootstrap_key_path}" ]; then
		if ! bootstrap_key_file="$(resolve_ssh_identity_file "${bootstrap_key_path}" "Bootstrap SSH key" 0)"; then
			return 1
		fi
		apply_identity_to_ssh_context "${bootstrap_key_file}" bdsc_bootstrap_ssh_opts_out_ref bdsc_bootstrap_nix_sshopts_out_ref
	fi
}

ensure_bootstrap_key_ready() {
	local node="$1" bootstrap_ssh_target="$2" bootstrap_nixbot_key_path="$3"
	shift 3
	local -a bootstrap_ssh_opts=("$@")

	if [ -z "${bootstrap_nixbot_key_path}" ]; then
		return 0
	fi
	if is_bootstrap_ready "${node}"; then
		echo "==> Reusing bootstrap readiness for ${node} from earlier step"
		return 0
	fi
	inject_bootstrap_nixbot_key "${node}" "${bootstrap_ssh_target}" "${bootstrap_nixbot_key_path}" "${bootstrap_ssh_opts[@]}" || return 1
	mark_bootstrap_ready "${node}"
}

set_prepared_deploy_context() {
	local node="$1" ssh_target="$2" nix_sshopts="$3" using_bootstrap_fallback="$4"
	local age_identity_key="$5" local_exec="$6"
	shift 6
	local -a ssh_opts=("$@")

	PREP_DEPLOY_NODE="${node}"
	PREP_DEPLOY_SSH_TARGET="${ssh_target}"
	PREP_DEPLOY_NIX_SSHOPTS="${nix_sshopts}"
	PREP_USING_BOOTSTRAP_FALLBACK="${using_bootstrap_fallback}"
	PREP_DEPLOY_AGE_IDENTITY_KEY="${age_identity_key}"
	PREP_DEPLOY_AGE_IDENTITY_FILE=""
	PREP_DEPLOY_AGE_IDENTITY_SHA=""
	PREP_DEPLOY_LOCAL_EXEC="${local_exec}"
	PREP_DEPLOY_SSH_OPTS=("${ssh_opts[@]}")
}

set_prepared_remote_deploy_context() {
	local node="$1" ssh_target="$2" nix_sshopts="$3" age_identity_key="$4"
	shift 4
	local -a ssh_opts=("$@")

	set_prepared_deploy_context \
		"${node}" \
		"${ssh_target}" \
		"${nix_sshopts}" \
		0 \
		"${age_identity_key}" \
		0 \
		"${ssh_opts[@]}"
}

clear_prepared_deploy_context() {
	PREP_DEPLOY_NODE=""
	PREP_DEPLOY_SSH_TARGET=""
	PREP_DEPLOY_NIX_SSHOPTS=""
	PREP_USING_BOOTSTRAP_FALLBACK=0
	PREP_DEPLOY_AGE_IDENTITY_KEY=""
	PREP_DEPLOY_AGE_IDENTITY_FILE=""
	PREP_DEPLOY_AGE_IDENTITY_SHA=""
	PREP_DEPLOY_LOCAL_EXEC=0
	PREP_DEPLOY_SELF_TARGET=0
	PREP_DEPLOY_SSH_OPTS=()
}

probe_primary_deploy_target() {
	local node="$1" ssh_target="$2"
	shift 2
	local -a ssh_opts=("$@")
	local attempt=1 rc=0 retry_sleep_secs=0 captured=""

	while :; do
		if run_supervised_combined_capture captured ssh "${ssh_opts[@]}" "${ssh_target}" true; then
			PRIMARY_PROBE_LAST_OUTPUT=""
			return 0
		else
			rc="$?"
		fi
		PRIMARY_PROBE_LAST_OUTPUT="${captured}"

		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		if ! transport_status_is_retryable "${rc}" || [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			return "${rc}"
		fi

		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		echo "Primary connectivity probe for ${ssh_target} transport unavailable; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		clear_control_master_socket "${node}" primary
		sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
	done
}

log_primary_probe_failure() {
	local label="$1" probe_output="$2"

	echo "==> ${label} failed" >&2
	[ -n "${probe_output}" ] || return 0

	while IFS= read -r line; do
		[ -n "${line}" ] || continue
		echo "    ${line}" >&2
	done <<<"${probe_output}"
}

primary_probe_failure_is_temporary_transport() {
	local probe_output="$1"

	[ -n "${probe_output}" ] || return 1

	grep -Eq \
		"Connection timed out|Connection timed out during banner exchange|No route to host|Connection reset by peer|Connection closed by remote host|kex_exchange_identification|ssh_exchange_identification|stdio forwarding failed|mux_client_request_session|Broken pipe" \
		<<<"${probe_output}"
}

host_probe_output_suggests_routing() {
	local probe_output="$1"

	[ -n "${probe_output}" ] || return 1
	command_output_is_host_key_verification "${probe_output}" && return 1
	primary_probe_failure_is_temporary_transport "${probe_output}" ||
		command_output_is_transport_loss "${probe_output}" ||
		command_output_is_pre_admission_ssh_failure "${probe_output}"
}

ensure_primary_deploy_connectivity() {
	local node="$1" host="$2" port="$3" bootstrap_port="$4" known_hosts="$5" ssh_target="$6"
	local full_proxy_chain="$7" effective_proxy_chain="$8" proxy_command="$9"
	local key_path="${10}" bootstrap_key_path="${11}" age_identity_key="${12}"
	# shellcheck disable=SC2178,SC2034
	local -n epdc_ssh_opts_inout_ref="${13}" epdc_bootstrap_ssh_opts_inout_ref="${15}"
	# shellcheck disable=SC2178,SC2034
	local -n epdc_nix_sshopts_inout_ref="${14}" epdc_bootstrap_nix_sshopts_inout_ref="${16}"
	local direct_probe_output="" proxied_probe_output=""

	if probe_primary_deploy_target "${node}" "${ssh_target}" "${epdc_ssh_opts_inout_ref[@]}"; then
		mark_primary_ready "${node}"
		return 0
	fi
	direct_probe_output="${PRIMARY_PROBE_LAST_OUTPUT}"

	if [ -z "${full_proxy_chain}" ] || [ "${full_proxy_chain}" = "${effective_proxy_chain}" ]; then
		log_primary_probe_failure "Primary deploy target ${ssh_target}" "${direct_probe_output}"
		if host_probe_output_suggests_routing "${direct_probe_output}"; then
			host_routing_failure_hint "${node}"
		fi
		return 1
	fi

	log_primary_probe_failure "Direct path to ${ssh_target}" "${direct_probe_output}"
	echo "==> Direct path to ${ssh_target} is unavailable; retrying with configured proxy chain"
	build_deploy_ssh_contexts \
		"${node}" \
		"${host}" \
		"${port}" \
		"${bootstrap_port}" \
		"${known_hosts}" \
		"${full_proxy_chain}" \
		"${proxy_command}" \
		"${key_path}" \
		"${bootstrap_key_path}" \
		epdc_ssh_opts_inout_ref \
		epdc_nix_sshopts_inout_ref \
		epdc_bootstrap_ssh_opts_inout_ref \
		epdc_bootstrap_nix_sshopts_inout_ref || return 1

	set_prepared_remote_deploy_context \
		"${node}" \
		"${ssh_target}" \
		"${epdc_nix_sshopts_inout_ref}" \
		"${age_identity_key}" \
		"${epdc_ssh_opts_inout_ref[@]}"

	if probe_primary_deploy_target "${node}" "${ssh_target}" "${epdc_ssh_opts_inout_ref[@]}"; then
		mark_primary_ready "${node}"
		return 0
	fi
	proxied_probe_output="${PRIMARY_PROBE_LAST_OUTPUT}"
	log_primary_probe_failure \
		"Primary deploy target ${ssh_target} via configured proxy chain" \
		"${proxied_probe_output}"
	if host_probe_output_suggests_routing "${proxied_probe_output}"; then
		host_routing_failure_hint "${node}"
	fi

	return 1
}

prepare_bootstrap_deploy_context() {
	local node="$1" bootstrap_ssh_target="$2" bootstrap_nix_sshopts="$3"
	local age_identity_key="$4" bootstrap_key="$5"
	shift 5
	local -a bootstrap_ssh_opts=("$@")

	if [ -z "${bootstrap_ssh_target}" ] || [[ "${bootstrap_ssh_target}" == @* ]]; then
		echo "Host ${node} has no operatorUser configured; bootstrap requires operatorUser/operatorKey in hosts/nixbot.override.nix or --operator-user/--operator-key" >&2
		return 1
	fi
	ensure_bootstrap_key_ready "${node}" "${bootstrap_ssh_target}" "${bootstrap_key}" "${bootstrap_ssh_opts[@]}" || return 1
	set_prepared_deploy_context \
		"${node}" \
		"${bootstrap_ssh_target}" \
		"${bootstrap_nix_sshopts}" \
		1 \
		"${age_identity_key}" \
		0 \
		"${bootstrap_ssh_opts[@]}"
}

inject_host_age_identity_key() {
	local node="$1" local_exec="$2" ssh_target="$3" age_identity_key_file="$4"
	local expected_sha="$5" using_bootstrap_fallback="${6:-0}"
	shift 6
	local -a ssh_opts=("$@")
	local remote_dest="${REMOTE_NIXBOT_AGE_IDENTITY}"

	if [ -z "${age_identity_key_file}" ] || [ -z "${expected_sha}" ]; then
		return
	fi

	if [ "${DRY_RUN}" -eq 1 ]; then
		if [ "${local_exec}" -eq 1 ]; then
			echo "DRY: would inject host age identity ${age_identity_key_file} -> ${remote_dest}"
		else
			echo "DRY: would inject host age identity ${age_identity_key_file} -> ${ssh_target}:${remote_dest}"
		fi
		return
	fi

	# shellcheck disable=SC2016
	if target_file_matches_expected_value \
		"${local_exec}" \
		"${ssh_target}" \
		"${remote_dest}" \
		"${expected_sha}" \
		'set -- $(sha256sum "$DEST"); printf "%s\n" "$1"' \
		"${using_bootstrap_fallback}" \
		"${ssh_opts[@]}"; then
		echo "==> Skipping host age identity for ${node}; matching key already present on target"
		return
	fi

	echo "==> Injecting host age identity for ${node}"
	# shellcheck disable=SC2016
	if ! install_local_file_via_target \
		"${node}" \
		"host age identity" \
		"${local_exec}" \
		"${ssh_target}" \
		"${age_identity_key_file}" \
		"${REMOTE_AGE_IDENTITY_TMP_PREFIX}" \
		"${remote_dest}" \
		"${REMOTE_NIXBOT_AGE_DIR}" \
		"0710" \
		"0440" \
		"" \
		'sudo chown root:nixbot "${remote_dir}" "${remote_dest}"' \
		"" \
		"${using_bootstrap_fallback}" \
		"${ssh_opts[@]}"; then
		return 1
	fi
}

resolve_host_age_identity_key_file_and_sha() {
	local node="$1" age_identity_key_path="$2"
	local age_identity_key_file="" expected_sha=""

	ensure_tmp_dir
	if ! age_identity_key_file="$(resolve_runtime_key_file "${age_identity_key_path}")"; then
		return 1
	fi
	if [ ! -f "${age_identity_key_file}" ]; then
		echo "Host age identity key not found for ${node}: ${age_identity_key_path} (resolved: ${age_identity_key_file})" >&2
		return 1
	fi

	expected_sha="$(sha256sum "${age_identity_key_file}" | awk '{print $1}')"
	if [ -z "${expected_sha}" ]; then
		echo "Unable to compute host age identity checksum for ${node}" >&2
		return 1
	fi

	printf '%s\n%s\n' "${age_identity_key_file}" "${expected_sha}"
}

ensure_prepared_host_age_identity_material() {
	local node="${1:-${PREP_DEPLOY_NODE}}"
	local age_identity_key_path="${2:-${PREP_DEPLOY_AGE_IDENTITY_KEY}}"

	if [ -z "${age_identity_key_path}" ]; then
		PREP_DEPLOY_AGE_IDENTITY_FILE=""
		PREP_DEPLOY_AGE_IDENTITY_SHA=""
		return 0
	fi

	if [ -n "${PREP_DEPLOY_AGE_IDENTITY_FILE}" ] && [ -n "${PREP_DEPLOY_AGE_IDENTITY_SHA}" ]; then
		return 0
	fi

	if [ -z "${node}" ]; then
		echo "Missing deploy node for prepared host age identity resolution" >&2
		return 1
	fi

	{
		read -r PREP_DEPLOY_AGE_IDENTITY_FILE
		read -r PREP_DEPLOY_AGE_IDENTITY_SHA
	} < <(resolve_host_age_identity_key_file_and_sha "${node}" "${age_identity_key_path}") || return 1
}

prepare_deploy_context() {
	local node="$1" mode="${2:-normal}"
	local target_info="" user="" host="" port="" key_path="" known_hosts=""
	local bootstrap_key="" bootstrap_user="" bootstrap_port="" bootstrap_key_path=""
	local age_identity_key="" proxy_jump="" proxy_command="" full_proxy_chain="" effective_proxy_chain=""
	local ssh_target="" bootstrap_ssh_target=""
	local local_exec=0 primary_target_ready=1 self_target_match=0
	local -a ssh_opts=() bootstrap_ssh_opts=()
	local nix_sshopts="" bootstrap_nix_sshopts=""
	local -A target_fields=()

	clear_prepared_deploy_context

	target_info="$(resolve_deploy_target "${node}")" || return 1
	json_object_to_bash_map "${target_info}" target_fields || return 1
	user="${target_fields[user]:-}"
	host="${target_fields[target]:-}"
	port="${target_fields[port]:-22}"
	key_path="${target_fields[keyPath]:-}"
	known_hosts="${target_fields[knownHosts]:-}"
	bootstrap_key="${target_fields[bootstrapKey]:-}"
	bootstrap_user="${target_fields[bootstrapUser]:-}"
	bootstrap_port="${target_fields[bootstrapPort]:-${port}}"
	bootstrap_key_path="${target_fields[bootstrapKeyPath]:-}"
	age_identity_key="${target_fields[ageIdentityKey]:-}"
	proxy_jump="${target_fields[proxyJump]:-}"
	proxy_command="${target_fields[proxyCommand]:-}"

	ssh_target="${user}@${host}"
	if [ -n "${bootstrap_user}" ]; then
		bootstrap_ssh_target="${bootstrap_user}@${host}"
	else
		bootstrap_ssh_target=""
	fi

	if should_use_local_self_target &&
		{ local_host_matches_identifier "${node}" || local_host_matches_identifier "${host}"; }; then
		self_target_match=1
	fi
	PREP_DEPLOY_SELF_TARGET="${self_target_match}"
	if [ "${self_target_match}" -eq 1 ] &&
		can_execute_self_target_locally_as_deploy_user "${user}"; then
		emit_self_target_notice_once \
			"${node}:local-exec" \
			"==> Deploy target ${ssh_target} matches current host; using local execution as $(id -un)"
		set_prepared_deploy_context \
			"${node}" \
			"" \
			"" \
			0 \
			"${age_identity_key}" \
			1
		return 0
	elif [ "${self_target_match}" -eq 1 ] && [ "${mode}" != "primary-only" ]; then
		emit_self_target_notice_once \
			"${node}:preserve-ssh" \
			"==> Self-target ${ssh_target}; current user $(id -un) != ${user}, keeping SSH route"
	fi
	if [ -n "${proxy_jump}" ]; then
		full_proxy_chain="$(resolve_proxy_chain "${proxy_jump}")"
		effective_proxy_chain="$(resolve_effective_proxy_chain "${proxy_jump}")"
	fi

	build_deploy_ssh_contexts \
		"${node}" \
		"${host}" \
		"${port}" \
		"${bootstrap_port}" \
		"${known_hosts}" \
		"${effective_proxy_chain}" \
		"${proxy_command}" \
		"${key_path}" \
		"${bootstrap_key_path}" \
		ssh_opts \
		nix_sshopts \
		bootstrap_ssh_opts \
		bootstrap_nix_sshopts || return 1

	set_prepared_remote_deploy_context \
		"${node}" \
		"${ssh_target}" \
		"${nix_sshopts}" \
		"${age_identity_key}" \
		"${ssh_opts[@]}"

	if [ "${DRY_RUN}" -eq 0 ] && is_primary_ready "${node}"; then
		return 0
	fi

	if [ "${mode}" = "primary-only" ]; then
		:
	elif [ "${FORCE_BOOTSTRAP_PATH}" -eq 1 ]; then
		if [ -z "${bootstrap_user}" ]; then
			echo "Host ${node} has no operatorUser configured; --bootstrap requires operatorUser/operatorKey in hosts/nixbot.override.nix or --operator-user/--operator-key" >&2
			return 1
		fi
		echo "==> Forcing bootstrap path for ${node}: ${bootstrap_ssh_target}"
		prepare_bootstrap_deploy_context \
			"${node}" \
			"${bootstrap_ssh_target}" \
			"${bootstrap_nix_sshopts}" \
			"${age_identity_key}" \
			"${bootstrap_key}" \
			"${bootstrap_ssh_opts[@]}" || return 1
		return
	fi

	if [ "${DRY_RUN}" -eq 0 ]; then
		if ! ensure_primary_deploy_connectivity \
			"${node}" \
			"${host}" \
			"${port}" \
			"${bootstrap_port}" \
			"${known_hosts}" \
			"${ssh_target}" \
			"${full_proxy_chain}" \
			"${effective_proxy_chain}" \
			"${proxy_command}" \
			"${key_path}" \
			"${bootstrap_key_path}" \
			"${age_identity_key}" \
			ssh_opts \
			nix_sshopts \
			bootstrap_ssh_opts \
			bootstrap_nix_sshopts; then
			primary_target_ready=0
		fi

		if [ "${mode}" = "primary-only" ]; then
			[ "${primary_target_ready}" -eq 1 ] || return 1
		elif [ "${self_target_match}" -eq 1 ] &&
			can_execute_self_target_locally_as_deploy_user "${user}" &&
			[ "${primary_target_ready}" -eq 0 ]; then
			echo "==> Primary deploy target ${ssh_target} is unavailable on self-target run; falling back to local execution as $(id -un)" >&2
			local_exec=1
			set_prepared_deploy_context \
				"${node}" \
				"" \
				"" \
				0 \
				"${age_identity_key}" \
				1
			return 0
		elif [ -n "${bootstrap_user}" ] && [ "${bootstrap_user}" != "${user}" ]; then
			if [ "${primary_target_ready}" -eq 0 ]; then
				local bootstrap_readiness_source=""

				if primary_probe_failure_is_temporary_transport "${PRIMARY_PROBE_LAST_OUTPUT}"; then
					echo "==> Primary deploy target ${ssh_target} has a temporary transport failure; delaying bootstrap fallback" >&2
					return 255
				fi

				if is_bootstrap_ready "${node}"; then
					echo "==> Reusing bootstrap readiness for ${node} from earlier step"
					bootstrap_readiness_source="cached"
				elif [ -n "${bootstrap_key}" ]; then
					clear_control_master_socket "${node}" primary
					if check_bootstrap_via_forced_command "${node}" "${ssh_target}" "${ssh_opts[@]}"; then
						bootstrap_readiness_source="forced-command"
						mark_bootstrap_ready "${node}"
					else
						ensure_bootstrap_key_ready "${node}" "${bootstrap_ssh_target}" "${bootstrap_key}" "${bootstrap_ssh_opts[@]}" || return 1
						bootstrap_readiness_source="injected"
					fi
				else
					ensure_bootstrap_key_ready "${node}" "${bootstrap_ssh_target}" "${bootstrap_key}" "${bootstrap_ssh_opts[@]}" || return 1
					bootstrap_readiness_source="injected"
				fi

				if [ "${bootstrap_readiness_source}" != "forced-command" ]; then
					clear_control_master_socket "${node}" primary
					if ensure_primary_deploy_connectivity \
						"${node}" \
						"${host}" \
						"${port}" \
						"${bootstrap_port}" \
						"${known_hosts}" \
						"${ssh_target}" \
						"${full_proxy_chain}" \
						"${effective_proxy_chain}" \
						"${proxy_command}" \
						"${key_path}" \
						"${bootstrap_key_path}" \
						"${age_identity_key}" \
						ssh_opts \
						nix_sshopts \
						bootstrap_ssh_opts \
						bootstrap_nix_sshopts; then
						echo "==> Bootstrap preparation restored primary deploy target ${ssh_target}"
						return 0
					fi
				fi

				case "${bootstrap_readiness_source}" in
				forced-command)
					echo "==> Bootstrap check passed for ${ssh_target}, but primary shell access is still unavailable; using bootstrap target ${bootstrap_ssh_target} for deploy"
					;;
				cached)
					echo "==> Primary deploy target ${ssh_target} is still unavailable; reusing cached bootstrap path ${bootstrap_ssh_target}"
					;;
				*)
					echo "==> Primary deploy target ${ssh_target} is unavailable; falling back to bootstrap target ${bootstrap_ssh_target} for this run"
					;;
				esac

				prepare_bootstrap_deploy_context \
					"${node}" \
					"${bootstrap_ssh_target}" \
					"${bootstrap_nix_sshopts}" \
					"${age_identity_key}" \
					"${bootstrap_key}" \
					"${bootstrap_ssh_opts[@]}" || return 1
				return
			fi
		elif [ "${primary_target_ready}" -eq 0 ]; then
			echo "==> Primary deploy target ${ssh_target} is unavailable; no operatorUser configured, skipping bootstrap fallback for ${node}" >&2
			return 1
		else
			if [ -n "${bootstrap_user}" ] && [ "${bootstrap_user}" != "${user}" ]; then
				ensure_bootstrap_key_ready "${node}" "${bootstrap_ssh_target}" "${bootstrap_key}" "${bootstrap_ssh_opts[@]}" || return 1
			fi
		fi
	elif [ -n "${bootstrap_key}" ] && [ -n "${bootstrap_user}" ] && [ "${bootstrap_user}" != "${user}" ] && [ "${mode}" != "primary-only" ]; then
		ensure_bootstrap_key_ready "${node}" "${bootstrap_ssh_target}" "${bootstrap_key}" "${bootstrap_ssh_opts[@]}" || return 1
	fi
}

run_prepared_deploy_command() {
	local tty_mode="$1" target_cmd="$2"
	local rc=0

	if ! require_prepared_deploy_context "run_prepared_deploy_command"; then
		return 1
	fi

	if [ "${DRY_RUN}" -eq 1 ]; then
		if [ "${PREP_DEPLOY_LOCAL_EXEC}" -eq 1 ]; then
			printf 'bash -c %q\n' "${target_cmd}"
		else
			if [ "${tty_mode}" -eq 1 ]; then
				printf 'ssh -tt '
			elif [ -n "${RUN_TARGET_COMMAND_TIMEOUT_SECS:-}" ]; then
				printf 'timeout %q ssh ' "${RUN_TARGET_COMMAND_TIMEOUT_SECS}s"
			else
				printf 'ssh '
			fi
			printf '%q ' "${PREP_DEPLOY_SSH_OPTS[@]}" "${PREP_DEPLOY_SSH_TARGET}" "${target_cmd}"
			echo
		fi
		return 0
	fi

	if run_target_command \
		"${PREP_DEPLOY_LOCAL_EXEC}" \
		"${PREP_DEPLOY_SSH_TARGET}" \
		"${tty_mode}" \
		"${target_cmd}" \
		"${PREP_DEPLOY_SSH_OPTS[@]}"; then
		if [ -n "${PREP_DEPLOY_NODE}" ] && [ "${PREP_USING_BOOTSTRAP_FALLBACK}" -eq 0 ]; then
			mark_primary_ready "${PREP_DEPLOY_NODE}"
		fi
		return 0
	else
		rc="$?"
	fi

	return "${rc}"
}

ssh_opts_without_control_master() {
	local out_name="$1"
	shift
	# shellcheck disable=SC2178
	local -n sowcm_out_ref="${out_name}"
	local opt="" value="" i=0
	local -a opts=("$@")

	sowcm_out_ref=()
	for ((i = 0; i < ${#opts[@]}; i++)); do
		opt="${opts[${i}]}"
		if [ "${opt}" = "-o" ] && [ $((i + 1)) -lt "${#opts[@]}" ]; then
			value="${opts[$((i + 1))]}"
			case "${value}" in
			ControlMaster=* | ControlPath=* | ControlPersist=*)
				i=$((i + 1))
				continue
				;;
			esac
			sowcm_out_ref+=("${opt}" "${value}")
			i=$((i + 1))
			continue
		fi

		case "${opt}" in
		-oControlMaster=* | -oControlPath=* | -oControlPersist=*)
			continue
			;;
		esac
		sowcm_out_ref+=("${opt}")
	done

	sowcm_out_ref+=(-o ControlMaster=no -o ControlPath=none)
}

run_prepared_deploy_command_without_control_master() {
	local tty_mode="$1" target_cmd="$2" rc=0
	local -a saved_ssh_opts=("${PREP_DEPLOY_SSH_OPTS[@]}") isolated_ssh_opts=()

	ssh_opts_without_control_master isolated_ssh_opts "${saved_ssh_opts[@]}"
	PREP_DEPLOY_SSH_OPTS=("${isolated_ssh_opts[@]}")
	run_prepared_deploy_command "${tty_mode}" "${target_cmd}" || rc="$?"
	PREP_DEPLOY_SSH_OPTS=("${saved_ssh_opts[@]}")
	return "${rc}"
}

require_prepared_deploy_context() {
	local caller="${1:-prepared deploy command}"

	if [ "${PREP_DEPLOY_LOCAL_EXEC}" -eq 1 ]; then
		return 0
	fi
	if [ -n "${PREP_DEPLOY_SSH_TARGET}" ]; then
		return 0
	fi

	echo "${caller}: missing prepared SSH target; call prepare_deploy_context in the same shell before running prepared commands" >&2
	return 1
}

refresh_prepared_primary_target() {
	local node="${PREP_DEPLOY_NODE}"

	[ -n "${PREP_DEPLOY_NODE}" ] || return 0
	[ "${PREP_DEPLOY_LOCAL_EXEC}" -eq 0 ] || return 0
	# Bootstrap-fallback retries are already operating on the prepared bootstrap
	# transport. Re-probing the primary path here only adds misleading fallback
	# noise and does not affect the in-flight retry arguments.
	[ "${PREP_USING_BOOTSTRAP_FALLBACK}" -eq 0 ] || return 0

	clear_primary_ready "${node}"
	clear_control_master_socket "${node}" primary
	prepare_deploy_context "${node}" primary-only
}

run_prepared_deploy_command_with_retry() {
	local tty_mode="$1" retry_label="$2" target_cmd="$3"

	retry_transport_command \
		"${retry_label}" \
		refresh_prepared_primary_target \
		run_prepared_deploy_command \
		"${tty_mode}" \
		"${target_cmd}"
}

run_prepared_deploy_command_with_bounded_retry() {
	local tty_mode="$1" retry_label="$2" timeout_secs="$3" target_cmd="$4"

	retry_transport_command \
		"${retry_label}" \
		refresh_prepared_primary_target \
		run_prepared_deploy_command_with_timeout \
		"${tty_mode}" \
		"${timeout_secs}" \
		"${target_cmd}"
}

run_prepared_deploy_command_with_timeout() {
	local tty_mode="$1" timeout_secs="$2" target_cmd="$3"

	RUN_TARGET_COMMAND_TIMEOUT_SECS="${timeout_secs}" \
		run_prepared_deploy_command "${tty_mode}" "${target_cmd}"
}

run_prepared_deploy_command_without_control_master_with_timeout() {
	local tty_mode="$1" timeout_secs="$2" target_cmd="$3"

	RUN_TARGET_COMMAND_TIMEOUT_SECS="${timeout_secs}" \
		run_prepared_deploy_command_without_control_master "${tty_mode}" "${target_cmd}"
}

prepared_target_has_passwordless_sudo() {
	local deploy_user=""

	[ -n "${PREP_DEPLOY_SSH_TARGET}" ] || return 1

	deploy_user="$(resolve_target_command_user "${PREP_DEPLOY_LOCAL_EXEC}" "${PREP_DEPLOY_SSH_TARGET}")"
	if [ "${deploy_user}" = "root" ]; then
		return 0
	fi

	if run_prepared_deploy_command 0 "sudo -n true" >/dev/null 2>&1; then
		return 0
	fi

	return 1
}

_remote_check_activation_context_file_value() {
	local remote_dest="$1" expected_value="$2" read_cmd="$3" sudo_cmd="$4"
	local current=""
	local activation_runtime_path="/run/wrappers/bin:/run/current-system/sw/bin"
	local activation_shell="/run/current-system/sw/bin/sh"
	export PATH="${activation_runtime_path}${PATH:+:${PATH}}"
	if ! command -v sudo >/dev/null 2>&1; then
		echo "sudo is required to validate ${remote_dest}" >&2
		return 1
	fi

	current="$(
		DEST="${remote_dest}" \
			${sudo_cmd} env DEST="${remote_dest}" sh -c \
			"systemd-run --wait --pipe --quiet --service-type=exec env PATH=\"${activation_runtime_path}\" DEST=\"\$DEST\" \"${activation_shell}\" -c $(printf '%q' "${read_cmd}") 2>/dev/null" \
			2>/dev/null || true
	)"
	[ "${current}" = "${expected_value}" ]
}

build_remote_activation_context_file_value_check_cmd() {
	local remote_dest="$1" expected_value="$2" read_cmd="$3" ask_sudo_password="${4:-0}"
	local sudo_cmd="sudo -n" invoke_cmd=""

	if [ "${ask_sudo_password}" -eq 1 ]; then
		sudo_cmd="sudo"
	fi

	printf -v invoke_cmd '_remote_check_activation_context_file_value %q %q %q %q' \
		"${remote_dest}" \
		"${expected_value}" \
		"${read_cmd}" \
		"${sudo_cmd}"

	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_check_activation_context_file_value
}

wait_for_prepared_host_age_identity_activation_visibility() {
	local node="$1" expected_sha="$2"
	local check_cmd="" ask_sudo_password=0 tty_mode=0
	local -a sudo_policy=()
	local attempt=1 max_attempts=10

	[ "${DRY_RUN}" -eq 0 ] || return 0

	[ -n "${expected_sha}" ] || return 0

	mapfile -t sudo_policy < <(resolve_target_sudo_policy "${PREP_DEPLOY_LOCAL_EXEC}" "${PREP_DEPLOY_SSH_TARGET}" "${PREP_USING_BOOTSTRAP_FALLBACK}")
	ask_sudo_password="${sudo_policy[1]:-0}"
	tty_mode="${sudo_policy[2]:-0}"
	# shellcheck disable=SC2016
	check_cmd="$(build_remote_activation_context_file_value_check_cmd \
		"${REMOTE_NIXBOT_AGE_IDENTITY}" \
		"${expected_sha}" \
		'set -- $(sha256sum "$DEST"); printf "%s\n" "$1"' \
		"${ask_sudo_password}")"

	while [ "${attempt}" -le "${max_attempts}" ]; do
		if run_prepared_deploy_command_with_retry \
			"${tty_mode}" \
			"Activation-context host age identity validation on ${PREP_DEPLOY_SSH_TARGET}" \
			"${check_cmd}"; then
			return 0
		fi

		if [ "${attempt}" -ge "${max_attempts}" ]; then
			echo "Activation context never saw host age identity for ${node} after ${max_attempts} attempts" >&2
			return 1
		fi

		echo "==> Waiting for activation context to see host age identity for ${node} (${attempt}/${max_attempts})" >&2
		sleep_for_retry_or_signal 1 || return "$?"
		attempt=$((attempt + 1))
	done
}

build_remote_runtime_command() {
	local target_cmd="$1"

	# Automation payloads own their complete PATH and must not run as login
	# shells. A payload that enables nounset would otherwise leak that option
	# into /etc/bash_logout and turn a successful remote mutation into failure.
	printf 'env PATH=%q %q -c %q\n' \
		"${REMOTE_RUNTIME_PATH}" \
		"${REMOTE_SYSTEM_BASH}" \
		"${target_cmd}"
}

build_wrapped_root_command() {
	local target_cmd="$1" deploy_user="$2" ask_sudo_password="$3"
	local shell_cmd="" sudo_prefix=""

	shell_cmd="$(build_remote_runtime_command "${target_cmd}")"
	if [ "${deploy_user}" = "root" ]; then
		printf '%s\n' "${shell_cmd}"
		return
	fi

	sudo_prefix="sudo -n"
	if [ "${ask_sudo_password}" -eq 1 ]; then
		sudo_prefix="sudo"
	fi

	printf '%s %s\n' "${sudo_prefix}" "${shell_cmd}"
}

run_host_root_command() {
	local node="$1" target_cmd="$2"
	local using_bootstrap_fallback="" deploy_user="" ask_sudo_password=0 tty_mode=0
	local wrapped_cmd=""
	local -a sudo_policy=()

	prepare_deploy_context "${node}" || return 1
	using_bootstrap_fallback="${PREP_USING_BOOTSTRAP_FALLBACK}"
	mapfile -t sudo_policy < <(
		resolve_target_sudo_policy \
			"${PREP_DEPLOY_LOCAL_EXEC}" \
			"${PREP_DEPLOY_SSH_TARGET}" \
			"${using_bootstrap_fallback}"
	)
	deploy_user="${sudo_policy[0]:-}"
	ask_sudo_password="${sudo_policy[1]:-0}"
	tty_mode="${sudo_policy[2]:-0}"

	wrapped_cmd="$(build_wrapped_root_command "${target_cmd}" "${deploy_user}" "${ask_sudo_password}")"
	run_prepared_deploy_command "${tty_mode}" "${wrapped_cmd}"
}

run_prepared_root_command() {
	local target_cmd="$1"
	local using_bootstrap_fallback="" deploy_user="" ask_sudo_password=0 tty_mode=0
	local wrapped_cmd=""
	local -a sudo_policy=()

	using_bootstrap_fallback="${PREP_USING_BOOTSTRAP_FALLBACK}"
	mapfile -t sudo_policy < <(
		resolve_target_sudo_policy \
			"${PREP_DEPLOY_LOCAL_EXEC}" \
			"${PREP_DEPLOY_SSH_TARGET}" \
			"${using_bootstrap_fallback}"
	)
	deploy_user="${sudo_policy[0]:-}"
	ask_sudo_password="${sudo_policy[1]:-0}"
	tty_mode="${sudo_policy[2]:-0}"

	wrapped_cmd="$(build_wrapped_root_command "${target_cmd}" "${deploy_user}" "${ask_sudo_password}")"
	run_prepared_deploy_command "${tty_mode}" "${wrapped_cmd}"
}

run_prepared_root_command_without_control_master() {
	local target_cmd="$1"
	local using_bootstrap_fallback="" deploy_user="" ask_sudo_password=0 tty_mode=0
	local wrapped_cmd=""
	local -a sudo_policy=()

	using_bootstrap_fallback="${PREP_USING_BOOTSTRAP_FALLBACK}"
	mapfile -t sudo_policy < <(
		resolve_target_sudo_policy \
			"${PREP_DEPLOY_LOCAL_EXEC}" \
			"${PREP_DEPLOY_SSH_TARGET}" \
			"${using_bootstrap_fallback}"
	)
	deploy_user="${sudo_policy[0]:-}"
	ask_sudo_password="${sudo_policy[1]:-0}"
	tty_mode="${sudo_policy[2]:-0}"

	wrapped_cmd="$(build_wrapped_root_command "${target_cmd}" "${deploy_user}" "${ask_sudo_password}")"
	run_prepared_deploy_command_without_control_master "${tty_mode}" "${wrapped_cmd}"
}

run_prepared_root_command_without_control_master_with_timeout() {
	local timeout_secs="$1" target_cmd="$2"

	RUN_TARGET_COMMAND_TIMEOUT_SECS="${timeout_secs}" \
		run_prepared_root_command_without_control_master "${target_cmd}"
}

run_prepared_root_command_with_retry() {
	local retry_label="$1" target_cmd="$2"

	retry_transport_command \
		"${retry_label}" \
		refresh_prepared_primary_target \
		run_prepared_root_command \
		"${target_cmd}"
}

run_prepared_cache_copy_with_retry() {
	local node="$1" system_path="$2" target_cmd="$3"
	local attempt=1 rc=0 retry_sleep_secs=0

	while :; do
		ensure_remote_build_output_available "${node}" "${system_path}" || return "$?"
		if run_prepared_root_command_with_retry \
			"Build-cache copy to ${node}" \
			"${target_cmd}"; then
			return 0
		else
			rc="$?"
		fi
		if is_signal_exit_status "${rc}" || [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			return "${rc}"
		fi

		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		echo "Build-cache copy to ${node} failed; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
		refresh_prepared_primary_target || return "$?"
	done
}

run_named_prepared_root_command() {
	local phase_name="$1" parent="$2" resources="$3" target_cmd="$4"
	local rc=0 start_epoch="" elapsed_secs=0

	start_epoch="$(date +%s)"

	if retry_transport_command \
		"Parent readiness ${phase_name} on ${parent}" \
		refresh_prepared_primary_target \
		run_prepared_root_command \
		"${target_cmd}"; then
		elapsed_secs="$(($(date +%s) - start_epoch))"
		NIXBOT_PARENT_READINESS_LAST_ELAPSED_SECS="${elapsed_secs}"
		if [ "${elapsed_secs}" -ge "${NIXBOT_PARENT_READINESS_SLOW_SECS}" ]; then
			echo "[parent-readiness] ${parent}: ${phase_name} ok for ${resources} after ${elapsed_secs}s" >&2
		fi
		return 0
	else
		rc="$?"
	fi

	elapsed_secs="$(($(date +%s) - start_epoch))"
	echo "[parent-readiness] ${parent}: ${phase_name} failed for ${resources} after ${elapsed_secs}s" >&2
	return "${rc}"
}

log_parent_readiness_ok() {
	local parent="$1" elapsed_secs="$2"

	echo "[parent-readiness] ${parent}: ok (${elapsed_secs}s)" >&2
}

run_host_operation_with_retry_budget() {
	local node="$1" operation_label="$2" ready_timeout="$3" ready_interval_secs="$4"
	shift 4

	local parent_host="" max_attempts=0 attempt=1 rc=0

	[ "${DRY_RUN}" -eq 0 ] || {
		"$@"
		return "$?"
	}

	parent_host="$(host_parent_for "${node}")"
	if [ "${ready_interval_secs}" -lt 1 ]; then
		ready_interval_secs=1
	fi
	max_attempts=$((((ready_timeout - 1) / ready_interval_secs) + 1))

	while :; do
		clear_primary_ready "${node}"
		if "$@"; then
			return 0
		else
			rc="$?"
		fi
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		if [ "${attempt}" -ge "${max_attempts}" ]; then
			return "${rc}"
		fi

		if [ -n "${parent_host}" ]; then
			echo "[${node}] deploy | ${operation_label} attempt ${attempt}/${max_attempts} failed after parent barrier (${parent_host}); retrying in ${ready_interval_secs}s" >&2
		else
			echo "[${node}] deploy | ${operation_label} attempt ${attempt}/${max_attempts} failed; retrying in ${ready_interval_secs}s" >&2
		fi
		sleep_for_retry_or_signal "${ready_interval_secs}" || return "$?"
		attempt=$((attempt + 1))
	done
}

run_parented_host_operation_with_retry() {
	local node="$1" operation_label="$2"
	shift 2

	local parent_host="" ready_timeout=0 ready_interval_secs=0

	parent_host="$(host_parent_for "${node}")"
	if [ -n "${parent_host}" ]; then
		ready_timeout="${NIXBOT_PARENT_SNAPSHOT_READY_TIMEOUT}"
		ready_interval_secs="${NIXBOT_PARENT_SNAPSHOT_READY_INTERVAL_SECS}"
	else
		ready_interval_secs="${NIXBOT_TRANSPORT_RETRY_DELAY_SECS}"
		ready_timeout="$((NIXBOT_TRANSPORT_RETRY_ATTEMPTS * ready_interval_secs))"
	fi

	run_host_operation_with_retry_budget \
		"${node}" \
		"${operation_label}" \
		"${ready_timeout}" \
		"${ready_interval_secs}" \
		"$@"
}

run_post_switch_health_transport_preparation_with_retry() {
	local node="$1"

	run_host_operation_with_retry_budget \
		"${node}" \
		"health-check transport preparation" \
		"${NIXBOT_PARENT_SNAPSHOT_READY_TIMEOUT}" \
		"${NIXBOT_PARENT_SNAPSHOT_READY_INTERVAL_SECS}" \
		prepare_deploy_context \
		"${node}" \
		primary-only
}

build_parent_resource_args() {
	local resource="" resource_args=""

	for resource in "$@"; do
		[ -n "${resource}" ] || continue
		printf -v resource_args '%s --machine %q' "${resource_args}" "${resource}"
	done

	printf '%s\n' "${resource_args}"
}

render_parent_command_template() {
	local template="$1" resource_args="$2" resource_label="${3:-}"
	local rendered="" resource_quoted=""

	printf -v resource_quoted '%q' "${resource_label}"
	rendered="${template//\{resource\}/${resource_quoted}}"
	rendered="${rendered//\{resourceArgs\}/${resource_args}}"
	rendered="${rendered//\{timeout\}/${NIXBOT_PARENT_SETTLE_TIMEOUT}}"
	printf '%s\n' "${rendered}"
}

validate_rendered_parent_command() {
	local rendered="$1"

	case "${rendered}" in
	*"{resource}"* | *"{resourceArgs}"* | *"{timeout}"*)
		echo "Parent readiness command still contains unresolved placeholders: ${rendered}" >&2
		return 1
		;;
	esac
}

parent_template_supports_batching() {
	local template="$1"

	[[ "${template}" == *"{resourceArgs}"* ]] && [[ "${template}" != *"{resource}"* ]]
}

ensure_deploy_wave_parent_readiness() {
	local node="" parent="" resource="" reconcile_template="" settle_template=""
	local group_key="" reconcile_cmd="" settle_cmd="" rendered_resource_args="" resource_args=""
	local group_elapsed_secs=0
	local -a group_order=() resources=()
	declare -A grouped_resources=() grouped_parents=() grouped_reconcile_templates=() grouped_settle_templates=()

	[ "$#" -gt 0 ] || return 0

	for node in "$@"; do
		[ -n "${node}" ] || continue
		parent="$(host_parent_for "${node}")"
		[ -n "${parent}" ] || continue
		resource="$(host_parent_resource_for "${node}")"
		[ -n "${resource}" ] || continue
		reconcile_template="$(host_parent_reconcile_template_for "${node}")"
		settle_template="$(host_parent_settle_template_for "${node}")"
		group_key="${parent}"$'\t'"${reconcile_template}"$'\t'"${settle_template}"

		if [ -z "${grouped_resources["${group_key}"]+x}" ]; then
			group_order+=("${group_key}")
			grouped_resources["${group_key}"]=""
			grouped_parents["${group_key}"]="${parent}"
			grouped_reconcile_templates["${group_key}"]="${reconcile_template}"
			grouped_settle_templates["${group_key}"]="${settle_template}"
		fi

		case " ${grouped_resources["${group_key}"]} " in
		*" ${resource} "*) ;;
		*)
			grouped_resources["${group_key}"]+="${grouped_resources["${group_key}"]:+ }${resource}"
			;;
		esac
	done

	for group_key in "${group_order[@]}"; do
		IFS=' ' read -r -a resources <<<"${grouped_resources["${group_key}"]}"
		[ "${#resources[@]}" -gt 0 ] || continue

		rendered_resource_args=""
		for resource in "${resources[@]}"; do
			[ -n "${resource}" ] || continue
			rendered_resource_args+="${rendered_resource_args:+, }${resource}"
		done

		group_elapsed_secs=0
		log_subsection "Parent Readiness: ${grouped_parents["${group_key}"]}"
		prepare_deploy_context "${grouped_parents["${group_key}"]}" || return 1
		if parent_template_supports_batching "${grouped_reconcile_templates["${group_key}"]}" &&
			parent_template_supports_batching "${grouped_settle_templates["${group_key}"]}"; then
			resource_args="$(build_parent_resource_args "${resources[@]}")"
			reconcile_cmd="$(
				render_parent_command_template \
					"${grouped_reconcile_templates["${group_key}"]}" \
					"${resource_args}" \
					"${resources[0]}"
			)"
			validate_rendered_parent_command "${reconcile_cmd}" || return 1
			settle_cmd="$(
				render_parent_command_template \
					"${grouped_settle_templates["${group_key}"]}" \
					"${resource_args}" \
					"${resources[0]}"
			)"
			validate_rendered_parent_command "${settle_cmd}" || return 1
			run_named_prepared_root_command \
				"reconcile" \
				"${grouped_parents["${group_key}"]}" \
				"${rendered_resource_args}" \
				"${reconcile_cmd}" || return 1
			group_elapsed_secs=$((group_elapsed_secs + NIXBOT_PARENT_READINESS_LAST_ELAPSED_SECS))
			run_named_prepared_root_command \
				"settle" \
				"${grouped_parents["${group_key}"]}" \
				"${rendered_resource_args}" \
				"${settle_cmd}" || return 1
			group_elapsed_secs=$((group_elapsed_secs + NIXBOT_PARENT_READINESS_LAST_ELAPSED_SECS))
			log_parent_readiness_ok "${grouped_parents["${group_key}"]}" "${group_elapsed_secs}"
			continue
		fi

		for resource in "${resources[@]}"; do
			[ -n "${resource}" ] || continue
			resource_args="$(build_parent_resource_args "${resource}")"
			reconcile_cmd="$(
				render_parent_command_template \
					"${grouped_reconcile_templates["${group_key}"]}" \
					"${resource_args}" \
					"${resource}"
			)"
			validate_rendered_parent_command "${reconcile_cmd}" || return 1
			settle_cmd="$(
				render_parent_command_template \
					"${grouped_settle_templates["${group_key}"]}" \
					"${resource_args}" \
					"${resource}"
			)"
			validate_rendered_parent_command "${settle_cmd}" || return 1
			run_named_prepared_root_command \
				"reconcile" \
				"${grouped_parents["${group_key}"]}" \
				"${resource}" \
				"${reconcile_cmd}" || return 1
			group_elapsed_secs=$((group_elapsed_secs + NIXBOT_PARENT_READINESS_LAST_ELAPSED_SECS))
			run_named_prepared_root_command \
				"settle" \
				"${grouped_parents["${group_key}"]}" \
				"${resource}" \
				"${settle_cmd}" || return 1
			group_elapsed_secs=$((group_elapsed_secs + NIXBOT_PARENT_READINESS_LAST_ELAPSED_SECS))
		done
		log_parent_readiness_ok "${grouped_parents["${group_key}"]}" "${group_elapsed_secs}"
	done
}

read_prepared_current_system_path() {
	run_prepared_deploy_command_with_bounded_retry \
		0 \
		"Current system read for ${PREP_DEPLOY_NODE:-target}" \
		"${NIXBOT_REMOTE_READ_TIMEOUT_SECS}" \
		"${REMOTE_SYSTEM_BIN_DIR}/readlink -f ${REMOTE_CURRENT_SYSTEM_PATH} 2>/dev/null || true"
}

read_prepared_current_system_path_without_control_master() {
	run_prepared_deploy_command_without_control_master_with_timeout \
		0 \
		"${NIXBOT_REMOTE_READ_TIMEOUT_SECS}" \
		"${REMOTE_SYSTEM_BIN_DIR}/readlink -f ${REMOTE_CURRENT_SYSTEM_PATH} 2>/dev/null || true"
}

read_prepared_system_profile_path() {
	run_prepared_deploy_command_with_bounded_retry \
		0 \
		"System profile read for ${PREP_DEPLOY_NODE:-target}" \
		"${NIXBOT_REMOTE_READ_TIMEOUT_SECS}" \
		"${REMOTE_SYSTEM_BIN_DIR}/readlink -f ${REMOTE_SYSTEM_PROFILE_PATH} 2>/dev/null || true"
}

prepare_host_age_identity_for_deploy() {
	local node="$1" require_age_identity_activation_visibility="${2:-0}"
	local age_identity_key=""

	prepare_deploy_context "${node}" || return 1
	age_identity_key="${PREP_DEPLOY_AGE_IDENTITY_KEY}"
	ensure_prepared_host_age_identity_material "${node}" "${age_identity_key}" || return 1

	inject_host_age_identity_key \
		"${node}" \
		"${PREP_DEPLOY_LOCAL_EXEC}" \
		"${PREP_DEPLOY_SSH_TARGET}" \
		"${PREP_DEPLOY_AGE_IDENTITY_FILE}" \
		"${PREP_DEPLOY_AGE_IDENTITY_SHA}" \
		"${PREP_USING_BOOTSTRAP_FALLBACK}" \
		"${PREP_DEPLOY_SSH_OPTS[@]}" || return 1

	if [ "${require_age_identity_activation_visibility}" -eq 1 ]; then
		wait_for_prepared_host_age_identity_activation_visibility \
			"${node}" \
			"${PREP_DEPLOY_AGE_IDENTITY_SHA}" || return 1
	fi
}

require_local_copy_primary_deploy_context() {
	local node="$1" prepared_user=""

	if [ "${PREP_DEPLOY_LOCAL_EXEC}" -ne 0 ] ||
		[ "${PREP_USING_BOOTSTRAP_FALLBACK}" -ne 1 ]; then
		return 0
	fi

	prepared_user="${PREP_DEPLOY_SSH_TARGET%%@*}"
	if [ "${prepared_user}" = "root" ] || [ "${prepared_user}" = "nixbot" ]; then
		return 0
	fi

	echo "==> Local relay deploy for ${node} needs primary deploy user; rechecking primary target"
	prepare_deploy_context "${node}" primary-only
}

prepare_host_transport_for_deploy() {
	local node="$1" require_age_identity_activation_visibility="${2:-0}"

	prepare_host_age_identity_for_deploy "${node}" "${require_age_identity_activation_visibility}" || return 1
	if [ "${BUILD_HOST}" = "local" ]; then
		require_local_copy_primary_deploy_context "${node}"
	fi
}

##### Host Phases #####

snapshot_host_generation() {
	local node="$1" snapshot_file="$2" remote_current_path=""

	log_host_stage "snapshot" "${node}"
	prepare_deploy_context "${node}" || return 1
	if ! remote_current_path="$(read_prepared_current_system_path)"; then
		remote_current_path=""
	fi

	if [ -z "${remote_current_path}" ]; then
		echo "${node}: snapshot failed" >&2
		return 1
	fi

	printf '%s\n' "${remote_current_path}" >"${snapshot_file}"
	echo "${remote_current_path}"
}

extract_nixos_system_path() {
	local input="$1" line="" system_path="" count=0

	while IFS= read -r line; do
		if [[ "${line}" =~ ^/nix/store/[^[:space:]]+-nixos-system-[^[:space:]]+$ ]]; then
			system_path="${line}"
			count=$((count + 1))
		fi
	done <<<"${input}"

	[ "${count}" -eq 1 ] || return 1
	printf '%s\n' "${system_path}"
}

read_snapshot_system_path_file() {
	local snapshot_file="$1" snapshot_content="" system_path=""

	[ -s "${snapshot_file}" ] || return 1
	snapshot_content="$(<"${snapshot_file}")"
	if ! system_path="$(extract_nixos_system_path "${snapshot_content}")"; then
		return 1
	fi

	printf '%s\n' "${system_path}"
}

snapshot_exists() {
	local snapshot_file="$1"

	read_snapshot_system_path_file "${snapshot_file}" >/dev/null
}

snapshot_deploy_skip_marker_file() {
	local snapshot_dir="$1" node="$2"

	printf '%s/%s.deploy-skip\n' "${snapshot_dir}" "${node}"
}

snapshot_deploy_skip_marked() {
	local snapshot_dir="$1" node="$2"

	[ -e "$(snapshot_deploy_skip_marker_file "${snapshot_dir}" "${node}")" ]
}

log_snapshot_deploy_skip() {
	local node="$1" message="skip deploy: gen up-to-date"

	if [ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ]; then
		printf '%s\n' "${message}" | host_log_filter "${node}" snapshot >&2
	else
		printf '[%s] snapshot | %s\n' "${node}" "${message}" >&2
	fi
}

wave_needs_snapshot_retry() {
	local snapshot_dir="$1"
	shift

	local node=""

	[ "${DRY_RUN}" -eq 0 ] || return 1
	[ "${ROLLBACK_ON_FAILURE}" -eq 1 ] || return 1

	for node in "$@"; do
		[ -n "${node}" ] || continue
		if host_deploy_stage_skipped "${node}"; then
			continue
		fi
		if ! snapshot_exists "${snapshot_dir}/${node}.path"; then
			return 0
		fi
	done

	return 1
}

wait_for_job_slot() {
	local -n wfjs_active_jobs_inout_ref="$1"
	local max_jobs="$2" wait_rc=0

	if cancel_requested; then
		wait_active_deploy_jobs_to_finish || true
		return "${NIXBOT_CANCEL_EXIT_STATUS}"
	fi

	if [ "${wfjs_active_jobs_inout_ref}" -ge "${max_jobs}" ]; then
		if wait -n; then
			:
		else
			wait_rc="$?"
			if cancel_requested; then
				wait_active_deploy_jobs_to_finish || true
				return "${NIXBOT_CANCEL_EXIT_STATUS}"
			fi
			if is_signal_exit_status "${wait_rc}"; then
				if [ "${NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS:-0}" -gt 0 ]; then
					NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS=$((NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS - 1))
					wfjs_active_jobs_inout_ref=$((wfjs_active_jobs_inout_ref - 1))
					return 0
				fi
				return "${wait_rc}"
			fi
		fi
		wfjs_active_jobs_inout_ref=$((wfjs_active_jobs_inout_ref - 1))
	fi
}

drain_job_slots() {
	local -n djs_active_jobs_inout_ref="$1"
	local wait_rc=0

	while [ "${djs_active_jobs_inout_ref}" -gt 0 ]; do
		if cancel_requested; then
			wait_active_deploy_jobs_to_finish || true
			return "${NIXBOT_CANCEL_EXIT_STATUS}"
		fi
		if wait -n; then
			:
		else
			wait_rc="$?"
			if cancel_requested; then
				wait_active_deploy_jobs_to_finish || true
				return "${NIXBOT_CANCEL_EXIT_STATUS}"
			fi
			if is_signal_exit_status "${wait_rc}"; then
				if [ "${NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS:-0}" -gt 0 ]; then
					NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS=$((NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS - 1))
					djs_active_jobs_inout_ref=$((djs_active_jobs_inout_ref - 1))
					continue
				fi
				return "${wait_rc}"
			fi
		fi
		djs_active_jobs_inout_ref=$((djs_active_jobs_inout_ref - 1))
	done
}

run_streamed_host_command() {
	local phase="$1" node="$2" log_file="${3:-}" output_pid="" rc=0
	shift 3

	if [ -n "${log_file}" ] && [ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ]; then
		if run_with_host_log_prefix_context "${phase}" \
			run_with_combined_output "$@" > >(tee_prefixed_host_logs "${node}" "${log_file}" "${phase}"); then
			:
		else
			rc="$?"
		fi
		output_pid="$!"
	elif [ -n "${log_file}" ]; then
		if run_with_combined_output "$@" > >(tee_plain_host_logs "${log_file}"); then
			:
		else
			rc="$?"
		fi
		output_pid="$!"
	elif [ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ]; then
		if run_with_host_log_prefix_context "${phase}" \
			run_with_combined_output "$@" > >(prefix_host_logs "${node}" "${phase}"); then
			:
		else
			rc="$?"
		fi
		output_pid="$!"
	else
		"$@" || rc="$?"
	fi
	if [ -n "${output_pid}" ]; then
		wait "${output_pid}" || true
	fi
	return "${rc}"
}

run_build_job() {
	local node="$1" out_file="$2" status_file="$3" log_file="${4:-}"
	local build_start_epoch="" built_out_path="" capture_file="" duration_file="" duration_secs=""
	local result_link="" rc="" safe_node=""

	safe_node="$(tr -c 'a-zA-Z0-9._-' '_' <<<"${node}")"
	result_link="$(tmp_runtime_dir_path build-results)/${safe_node}.result"
	duration_file="$(phase_dir_item_duration_file "$(dirname "${status_file}")" "${node}")"

	(
		set +e
		build_start_epoch="$(date +%s)"
		capture_file="$(tmp_runtime_mktemp stdout "build-output.${safe_node}.XXXXXX")"
		: >"${capture_file}"
		if [ -n "${log_file}" ]; then
			resolve_build_out_path "${node}" "${result_link}" \
				>"${capture_file}" \
				2> >(tee_host_log_filter "${node}" "${log_file}" build >&2)
			rc="$?"
		elif [ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ]; then
			resolve_build_out_path "${node}" "${result_link}" \
				>"${capture_file}" \
				2> >(host_log_filter "${node}" build >&2)
			rc="$?"
		else
			resolve_build_out_path "${node}" "${result_link}" >"${capture_file}"
			rc="$?"
		fi
		built_out_path="$(<"${capture_file}")"
		rm -f "${capture_file}"
		if [ "${rc}" = "0" ] && [ -n "${log_file}" ] && [ -n "${built_out_path}" ]; then
			printf '%s\n' "${built_out_path}" | append_host_log_filter "${node}" "${log_file}" build
		fi
		if [ "${rc}" = "0" ]; then
			printf '%s\n' "${built_out_path}" >"${out_file}"
		fi
		duration_secs="$(elapsed_seconds "${build_start_epoch}")"
		write_duration_file "${duration_file}" "${duration_secs}"
		log_host_phase_duration "${node}" build "${duration_secs}" "${log_file}"
		log_group_end_host_stage "build"
		write_status_file "${status_file}" "${rc}"
		exit "${rc}"
	)
}

record_phase_status() {
	local node="$1" status_file="$2"
	local -n rps_success_hosts_out_ref="$3" rps_failed_hosts_out_ref="$4"
	local rc=""

	if ! rc="$(read_status_file "${status_file}")"; then
		rps_failed_hosts_out_ref+=("${node}")
		return 1
	fi
	if [ "${rc}" != "0" ]; then
		rps_failed_hosts_out_ref+=("${node}")
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		return 1
	fi

	rps_success_hosts_out_ref+=("${node}")
	return 0
}

resolve_deploy_phase_result() {
	local node="$1" status_file="$2"
	local result_kind="" status=""

	result_kind=""
	status=""

	if ! status="$(read_status_file "${status_file}")"; then
		if host_optional_deploy_enabled "${node}"; then
			result_kind="optional-fail"
		else
			result_kind="fail"
		fi
		printf '%s\n%s\n' "${result_kind}" "${status}"
		return 0
	fi

	case "${status}" in
	0)
		result_kind="success"
		;;
	skip)
		result_kind="skip"
		;;
	*)
		if is_signal_exit_status "${status}"; then
			result_kind="signal"
		elif host_optional_deploy_enabled "${node}"; then
			result_kind="optional-fail"
		else
			result_kind="fail"
		fi
		;;
	esac

	printf '%s\n%s\n' "${result_kind}" "${status}"
}

deploy_status_is_required_failure() {
	local node="$1" status="$2"

	case "${status}" in
	0 | skip)
		return 1
		;;
	esac
	if is_signal_exit_status "${status}"; then
		return 1
	fi
	if host_optional_deploy_enabled "${node}"; then
		return 1
	fi

	return 0
}

find_completed_required_deploy_failure() {
	local deploy_status_dir="$1" node="" status_file="" status=""
	shift

	for node in "$@"; do
		[ -n "${node}" ] || continue
		if [ -e "$(deploy_pre_activation_cancel_marker_file "${node}")" ]; then
			continue
		fi
		status_file="$(phase_dir_item_status_file "${deploy_status_dir}" "${node}")"
		if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
			continue
		fi
		if deploy_status_is_required_failure "${node}" "${status}"; then
			printf '%s\n' "${node}"
			return 0
		fi
	done

	return 1
}

drain_deploy_wave_job_slots() {
	local -n ddwjs_active_jobs_inout_ref="$1"
	local deploy_status_dir="$2" started_hosts_name="$3" failed_node_out_name="$4"
	local -n ddwjs_started_hosts_in_ref="${started_hosts_name}"
	local -n ddwjs_failed_node_out_ref="${failed_node_out_name}"
	local wait_rc=0

	while [ "${ddwjs_active_jobs_inout_ref}" -gt 0 ]; do
		if cancel_requested; then
			wait_active_deploy_jobs_to_finish || true
			return "${NIXBOT_CANCEL_EXIT_STATUS}"
		fi
		if wait -n; then
			:
		else
			wait_rc="$?"
			if cancel_requested; then
				wait_active_deploy_jobs_to_finish || true
				return "${NIXBOT_CANCEL_EXIT_STATUS}"
			fi
			if is_signal_exit_status "${wait_rc}"; then
				if [ "${NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS:-0}" -gt 0 ]; then
					NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS=$((NIXBOT_DEPLOY_FAIL_FAST_PENDING_SIGNAL_JOBS - 1))
				else
					return "${wait_rc}"
				fi
			fi
		fi
		ddwjs_active_jobs_inout_ref=$((ddwjs_active_jobs_inout_ref - 1))
		if [ -z "${ddwjs_failed_node_out_ref}" ] &&
			ddwjs_failed_node_out_ref="$(
				find_completed_required_deploy_failure \
					"${deploy_status_dir}" \
					"${ddwjs_started_hosts_in_ref[@]}"
			)"; then
			terminate_pre_activation_deploy_jobs "${ddwjs_failed_node_out_ref}"
		fi
	done
}

append_unique_array_item() {
	# shellcheck disable=SC2178
	local -n auai_array_out_ref="$1"
	local item="$2"

	array_contains "${item}" "${auai_array_out_ref[@]}" || auai_array_out_ref+=("${item}")
}

collect_completed_deploy_wave_statuses() {
	local deploy_status_dir="$1"
	# shellcheck disable=SC2178,SC2034
	local -n ccdws_success_hosts_out_ref="$2"
	# shellcheck disable=SC2178,SC2034
	local -n ccdws_skipped_hosts_out_ref="$3"
	# shellcheck disable=SC2178,SC2034
	local -n ccdws_failed_hosts_out_ref="$4"
	shift 4

	local node="" status_file="" status=""

	for node in "$@"; do
		[ -n "${node}" ] || continue
		status_file="$(phase_dir_item_status_file "${deploy_status_dir}" "${node}")"
		if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
			continue
		fi
		case "${status}" in
		0)
			append_unique_array_item ccdws_success_hosts_out_ref "${node}"
			;;
		skip)
			append_unique_array_item ccdws_skipped_hosts_out_ref "${node}"
			;;
		*)
			append_unique_array_item ccdws_failed_hosts_out_ref "${node}"
			;;
		esac
	done

	return 0
}

classify_completed_deploy_jobs() {
	local deploy_status_dir="$1"
	local success_hosts_out_name="$2" skipped_hosts_out_name="$3"
	local optional_failed_hosts_out_name="$4" required_failed_hosts_out_name="$5"
	# shellcheck disable=SC2178,SC2034
	local -n ccdj_success_hosts_out_ref="${success_hosts_out_name}"
	# shellcheck disable=SC2178,SC2034
	local -n ccdj_skipped_hosts_out_ref="${skipped_hosts_out_name}"
	# shellcheck disable=SC2178,SC2034
	local -n ccdj_optional_failed_hosts_out_ref="${optional_failed_hosts_out_name}"
	# shellcheck disable=SC2178,SC2034
	local -n ccdj_required_failed_hosts_out_ref="${required_failed_hosts_out_name}"
	shift 5

	local node="" status_file="" result_kind="" status=""

	for node in "$@"; do
		[ -n "${node}" ] || continue
		status_file="$(phase_dir_item_status_file "${deploy_status_dir}" "${node}")"
		{
			read -r result_kind
			read -r status
		} < <(resolve_deploy_phase_result "${node}" "${status_file}")

		case "${result_kind}" in
		success)
			ccdj_success_hosts_out_ref+=("${node}")
			;;
		skip)
			ccdj_skipped_hosts_out_ref+=("${node}")
			;;
		optional-fail)
			ccdj_optional_failed_hosts_out_ref+=("${node}")
			;;
		signal)
			return "${status}"
			;;
		fail)
			ccdj_required_failed_hosts_out_ref+=("${node}")
			;;
		*)
			die "Unsupported deploy phase result for ${node}: ${result_kind}"
			;;
		esac
	done

	return 0
}

process_completed_deploy_wave_jobs() {
	local deploy_status_dir="$1" snapshot_dir="$2" rollback_log_dir="$3" rollback_status_dir="$4"
	local success_hosts_out_name="$5" skipped_hosts_out_name="$6" failed_hosts_out_name="$7"
	# shellcheck disable=SC2178
	local -n pcdwj_failed_hosts_out_ref="${failed_hosts_out_name}"
	shift 7

	local rc=0
	local -a optional_failed_hosts=() required_failed_hosts=()

	classify_completed_deploy_jobs \
		"${deploy_status_dir}" \
		"${success_hosts_out_name}" \
		"${skipped_hosts_out_name}" \
		optional_failed_hosts \
		required_failed_hosts \
		"$@" || return "$?"

	if [ "${#required_failed_hosts[@]}" -gt 0 ]; then
		pcdwj_failed_hosts_out_ref+=("${required_failed_hosts[@]}")
		rc=1
	fi

	if [ "${DRY_RUN}" -eq 0 ] && [ "${ROLLBACK_ON_FAILURE}" -eq 1 ]; then
		rollback_optional_deploy_hosts "${snapshot_dir}" "${rollback_log_dir}" "${rollback_status_dir}" "${optional_failed_hosts[@]}"
		rollback_failed_deploy_hosts "${snapshot_dir}" "${rollback_log_dir}" "${rollback_status_dir}" "${required_failed_hosts[@]}"
	fi

	return "${rc}"
}

handle_deploy_interrupt() {
	local interrupt_rc="$1" snapshot_dir="$2" deploy_status_dir="$3"
	local rollback_log_dir="$4" rollback_status_dir="$5"
	local success_hosts_out_name="$6" skipped_hosts_out_name="$7" failed_hosts_out_name="$8"
	# shellcheck disable=SC2178
	local -n hdi_success_hosts_out_ref="${success_hosts_out_name}"
	shift 8

	if active_deploys_registered && ! force_cancel_requested; then
		wait_active_deploy_jobs_to_finish || true
		if ! force_cancel_requested; then
			process_completed_deploy_wave_jobs \
				"${deploy_status_dir}" \
				"${snapshot_dir}" \
				"${rollback_log_dir}" \
				"${rollback_status_dir}" \
				"${success_hosts_out_name}" \
				"${skipped_hosts_out_name}" \
				"${failed_hosts_out_name}" \
				"$@" || true
			return "${interrupt_rc}"
		fi
	fi
	if force_cancel_requested; then
		cancel_active_deploy_activation_units
	fi
	terminate_background_jobs
	# Forward the original target names, not this helper's local nameref aliases.
	collect_completed_deploy_wave_statuses \
		"${deploy_status_dir}" \
		"${success_hosts_out_name}" \
		"${skipped_hosts_out_name}" \
		"${failed_hosts_out_name}" \
		"$@"
	maybe_rollback_successful_hosts "${snapshot_dir}" "${rollback_log_dir}" "${rollback_status_dir}" "${hdi_success_hosts_out_ref[@]}"
	return "${interrupt_rc}"
}

abort_deploy_on_signal() {
	local phase_rc="$1" snapshot_dir="$2" deploy_status_dir="$3"
	local rollback_log_dir="$4" rollback_status_dir="$5"
	local success_hosts_out_name="$6" skipped_hosts_out_name="$7" failed_hosts_out_name="$8"
	shift 8

	if ! is_signal_exit_status "${phase_rc}"; then
		return 1
	fi

	handle_deploy_interrupt \
		"${phase_rc}" \
		"${snapshot_dir}" \
		"${deploy_status_dir}" \
		"${rollback_log_dir}" \
		"${rollback_status_dir}" \
		"${success_hosts_out_name}" \
		"${skipped_hosts_out_name}" \
		"${failed_hosts_out_name}" \
		"$@"
}

run_acquire_job() {
	local node="$1" out_file="$2" status_file="$3" candidate_file="$4" log_file="${5:-}"
	local built_out_path="" acquire_start_epoch="" duration_file="" duration_secs=""
	local rc="" skip_marker=""

	wait_before_host_phase "${node}" "acquire"
	duration_file="$(phase_dir_item_duration_file "$(dirname "${status_file}")" "${node}")"
	(
		set +e
		skip_marker="${status_file}.skip"
		rm -f "${skip_marker}" "${candidate_file}"
		acquire_start_epoch="$(date +%s)"
		if [ ! -s "${out_file}" ]; then
			echo "Missing built output path for ${node}: ${out_file}" >&2
			rc=1
		else
			built_out_path="$(cat "${out_file}")"
			if run_streamed_host_command acquire "${node}" "${log_file}" acquire_host \
				"${node}" "${built_out_path}" "${skip_marker}" "${candidate_file}"; then
				rc=0
			else
				rc="$?"
			fi
		fi
		if [ "${rc}" = "0" ] && [ -e "${skip_marker}" ]; then
			write_status_file "${status_file}" "skip"
		elif [ "${rc}" = "0" ]; then
			if [ -s "${candidate_file}" ] &&
				[ "$(<"${candidate_file}")" = "${built_out_path}" ]; then
				write_status_file "${status_file}" 0
			else
				echo "Acquire completed without an exact candidate lease record for ${node}" >&2
				rc=1
				write_status_file "${status_file}" "${rc}"
			fi
		else
			write_status_file "${status_file}" "${rc}"
		fi
		duration_secs="$(elapsed_seconds "${acquire_start_epoch}")"
		write_duration_file "${duration_file}" "${duration_secs}"
		log_host_phase_duration "${node}" acquire "${duration_secs}" "${log_file}"
		log_group_end_host_stage "acquire"
		rm -f "${skip_marker}"
		exit "${rc}"
	)
}

run_deploy_job() {
	local node="$1" out_file="$2" status_file="$3" log_file="${4:-}"
	local candidate_file="${5:-}"
	local built_out_path="" deploy_start_epoch="" duration_file="" duration_secs=""
	local rc="" skip_marker=""

	wait_before_host_phase "${node}" "deploy"
	duration_file="$(phase_dir_item_duration_file "$(dirname "${status_file}")" "${node}")"

	(
		set +e
		skip_marker="${status_file}.skip"
		rm -f "${skip_marker}"
		deploy_start_epoch="$(date +%s)"
		if [ ! -s "${out_file}" ]; then
			echo "Missing built output path for ${node}: ${out_file}" >&2
			rc=1
		else
			built_out_path="$(cat "${out_file}")"
			if [ -z "${candidate_file}" ] || [ ! -s "${candidate_file}" ] ||
				[ "$(cat "${candidate_file}" 2>/dev/null)" != "${built_out_path}" ]; then
				echo "Missing or stale acquired candidate for ${node}: ${candidate_file}" >&2
				rc=1
			elif run_streamed_host_command deploy "${node}" "${log_file}" activate_acquired_host "${node}" "${built_out_path}"; then
				rc=0
			else
				rc="$?"
			fi
		fi
		log_group_end_host_stage "deploy"
		if [ "${rc}" = "0" ] && [ -e "${skip_marker}" ]; then
			write_status_file "${status_file}" "skip"
		else
			write_status_file "${status_file}" "${rc}"
		fi
		duration_secs="$(elapsed_seconds "${deploy_start_epoch}")"
		write_duration_file "${duration_file}" "${duration_secs}"
		log_host_phase_duration "${node}" deploy "${duration_secs}" "${log_file}"
		rm -f "${skip_marker}"
		exit "${rc}"
	)
}

print_host_failures() {
	local heading="$1" mode="${2:-plain}" log_dir="${3:-}" status_dir=""

	if [ "${mode}" = "build" ]; then
		status_dir="${4:-}"
		shift 4
	else
		shift 3
	fi

	local -a failed_hosts=("$@")
	local node="" status_file="" log_file="" rc=""

	[ "${#failed_hosts[@]}" -gt 0 ] || return 0

	echo "${heading} for ${#failed_hosts[@]} host(s):" >&2
	for node in "${failed_hosts[@]}"; do
		case "${mode}" in
		build)
			status_file="$(phase_dir_item_status_file "${status_dir}" "${node}")"
			log_file="$(phase_dir_item_log_file "${log_dir}" "${node}")"
			rc="unknown"
			if rc="$(read_status_file "${status_file}")"; then
				:
			fi

			if [ -f "${log_file}" ]; then
				echo "  - ${node} (exit=${rc}, log=${log_file})" >&2
			else
				echo "  - ${node} (exit=${rc})" >&2
			fi
			;;
		deploy)
			echo "  - ${node} (log=$(phase_dir_item_log_file "${log_dir}" "${node}"))" >&2
			;;
		snapshot)
			echo "  - ${node} (exit=snapshot)" >&2
			;;
		plain | *)
			echo "  - ${node}" >&2
			;;
		esac
	done
}

maybe_rollback_successful_hosts() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	shift 3

	local -a successful_hosts=("$@")
	local rollback_rc=0

	if [ "${DRY_RUN}" -eq 0 ] && [ "${ROLLBACK_ON_FAILURE}" -eq 1 ] && [ "${#successful_hosts[@]}" -gt 0 ]; then
		rollback_successful_hosts "${snapshot_dir}" "${rollback_log_dir}" "${rollback_status_dir}" "${successful_hosts[@]}" || {
			rollback_rc="$?"
			is_signal_exit_status "${rollback_rc}" && return "${rollback_rc}"
		}
	fi

	return 0
}

resolve_snapshot_wave_host_result() {
	local snapshot_dir="$1" node="$2"
	local result_kind="ok"

	if ! snapshot_exists "${snapshot_dir}/${node}.path"; then
		if host_optional_deploy_enabled "${node}"; then
			result_kind="optional-missing"
		else
			result_kind="fatal-missing"
		fi
	fi

	printf '%s\n' "${result_kind}"
}

process_snapshot_wave_results() {
	local snapshot_dir="$1"
	local -n pswr_snapshot_failed_hosts_out_ref="$2"
	# shellcheck disable=SC2178
	local -n pswr_deploy_failed_hosts_out_ref="$3"
	# shellcheck disable=SC2178,SC2034
	local -n pswr_deploy_skipped_hosts_out_ref="$4"
	shift 4

	local node="" result_kind="" fatal_failure=0

	for node in "$@"; do
		[ -n "${node}" ] || continue
		result_kind="$(resolve_snapshot_wave_host_result "${snapshot_dir}" "${node}")"
		case "${result_kind}" in
		ok) ;;
		optional-missing)
			echo "Unable to record pre-deploy generation for optional host ${node}; skipping deploy" >&2
			append_unique_array_item OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS "${node}"
			append_unique_array_item pswr_deploy_skipped_hosts_out_ref "${node}"
			;;
		fatal-missing)
			pswr_snapshot_failed_hosts_out_ref+=("${node}")
			pswr_deploy_failed_hosts_out_ref+=("${node}")
			fatal_failure=1
			;;
		*)
			die "Unsupported snapshot wave result for ${node}: ${result_kind}"
			;;
		esac
	done

	[ "${fatal_failure}" -eq 0 ]
}

mark_snapshot_matched_deploy_skips() {
	local snapshot_dir="$1" build_out_dir="$2" deploy_status_dir="$3"
	local deploy_skipped_hosts_out_name="$4"
	# shellcheck disable=SC2178,SC2034
	local -n msmds_deploy_skipped_hosts_out_ref="${deploy_skipped_hosts_out_name}"
	shift 4

	local node="" snapshot_path="" built_out_file="" built_out_path=""
	local marker_file="" status_file="" duration_file=""

	[ "${NIXBOT_IF_CHANGED}" -eq 1 ] || return 0

	for node in "$@"; do
		[ -n "${node}" ] || continue
		if host_deploy_stage_skipped "${node}"; then
			continue
		fi
		if array_contains "${node}" "${OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS[@]}"; then
			continue
		fi
		if ! snapshot_path="$(read_snapshot_system_path_file "${snapshot_dir}/${node}.path")"; then
			continue
		fi

		built_out_file="${build_out_dir}/${node}.path"
		[ -s "${built_out_file}" ] || continue
		built_out_path="$(<"${built_out_file}")"
		if [ "${snapshot_path}" != "${built_out_path}" ]; then
			continue
		fi

		marker_file="$(snapshot_deploy_skip_marker_file "${snapshot_dir}" "${node}")"
		status_file="$(phase_dir_item_status_file "${deploy_status_dir}" "${node}")"
		duration_file="$(phase_dir_item_duration_file "${deploy_status_dir}" "${node}")"
		: >"${marker_file}"
		write_status_file "${status_file}" "skip"
		write_duration_file "${duration_file}" 0
		append_unique_array_item msmds_deploy_skipped_hosts_out_ref "${node}"
		log_snapshot_deploy_skip "${node}"
	done
}

snapshot_host_with_retry() {
	local node="$1" snapshot_file="$2"
	local parent_host="" ready_timeout=0 ready_interval_secs=0 max_attempts=0 attempt=0 rc=0

	[ "${DRY_RUN}" -eq 0 ] || return 0
	[ "${ROLLBACK_ON_FAILURE}" -eq 1 ] || return 0

	if snapshot_exists "${snapshot_file}"; then
		return 0
	fi

	wait_before_host_phase "${node}" "snapshot"
	parent_host="$(host_parent_for "${node}")"
	if [ -z "${parent_host}" ]; then
		snapshot_host_generation "${node}" "${snapshot_file}"
		return "$?"
	fi

	ready_timeout="${NIXBOT_PARENT_SNAPSHOT_READY_TIMEOUT}"
	ready_interval_secs="${NIXBOT_PARENT_SNAPSHOT_READY_INTERVAL_SECS}"
	if [ "${ready_interval_secs}" -lt 1 ]; then
		ready_interval_secs=1
	fi
	max_attempts=$((((ready_timeout - 1) / ready_interval_secs) + 1))
	attempt=1

	while :; do
		if snapshot_host_generation "${node}" "${snapshot_file}"; then
			return 0
		fi
		rc="$?"
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		if [ "${attempt}" -ge "${max_attempts}" ]; then
			return 1
		fi

		echo "[${node}] snapshot | attempt ${attempt}/${max_attempts} failed after parent barrier (${parent_host}); retrying in ${ready_interval_secs}s" >&2
		sleep_for_retry_or_signal "${ready_interval_secs}" || return "$?"
		attempt=$((attempt + 1))
	done
}

run_snapshot_job() {
	local node="$1" snapshot_file="$2" status_file="${3:-}" log_file="${4:-}" rc=0

	(
		set +e
		if [ -n "${status_file}" ]; then
			rm -f "${status_file}"
		fi
		if [ -n "${log_file}" ]; then
			run_streamed_host_command snapshot "${node}" "${log_file}" snapshot_host_with_retry "${node}" "${snapshot_file}"
			rc="$?"
		else
			snapshot_host_with_retry "${node}" "${snapshot_file}"
			rc="$?"
		fi
		log_group_end_host_stage "snapshot"
		if [ -n "${status_file}" ]; then
			write_status_file "${status_file}" "${rc}"
		fi
		exit "${rc}"
	)
}

ensure_wave_snapshots() {
	local snapshot_dir="$1" snapshot_log_dir="$2" snapshot_status_dir="$3"
	local verify_parallel="${4:-0}" verify_parallel_jobs="${5:-1}"
	shift 5

	local node="" snapshot_file="" rc=0 active_jobs=0 status_file="" log_file="" status=""

	[ "${DRY_RUN}" -eq 0 ] || return 0
	[ "${ROLLBACK_ON_FAILURE}" -eq 1 ] || return 0
	[ "$#" -gt 0 ] || return 0

	for node in "$@"; do
		[ -n "${node}" ] || continue
		if host_deploy_stage_skipped "${node}"; then
			continue
		fi
		snapshot_file="${snapshot_dir}/${node}.path"
		if snapshot_exists "${snapshot_file}"; then
			continue
		fi

		if [ "${verify_parallel}" -eq 1 ]; then
			status_file="$(phase_dir_item_status_file "${snapshot_status_dir}" "${node}")"
			log_file="$(phase_dir_item_log_file "${snapshot_log_dir}" "${node}")"
			run_snapshot_job "${node}" "${snapshot_file}" "${status_file}" "${log_file}" &
			active_jobs=$((active_jobs + 1))
			wait_for_job_slot active_jobs "${verify_parallel_jobs}" || return "$?"
			continue
		fi

		if ! run_snapshot_job "${node}" "${snapshot_file}"; then
			echo "Unable to record pre-deploy generation for ${node}; refusing deploy without rollback snapshot" >&2
			rc=1
		fi
	done

	if [ "${verify_parallel}" -eq 1 ]; then
		drain_job_slots active_jobs || return "$?"
		for node in "$@"; do
			[ -n "${node}" ] || continue
			if host_deploy_stage_skipped "${node}"; then
				continue
			fi
			snapshot_file="${snapshot_dir}/${node}.path"
			if snapshot_exists "${snapshot_file}"; then
				continue
			fi
			status_file="$(phase_dir_item_status_file "${snapshot_status_dir}" "${node}")"
			if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
				echo "Unable to record pre-deploy generation for ${node}; refusing deploy without rollback snapshot" >&2
				rc=1
				continue
			fi
			if [ "${status}" != "0" ]; then
				echo "Unable to record pre-deploy generation for ${node}; refusing deploy without rollback snapshot" >&2
				rc=1
			fi
		done
	fi

	return "${rc}"
}

wait_for_in_flight_deploy_activation() {
	local node="$1"
	local deploy_unit="" wait_start_epoch="" elapsed_secs="" max_wait_secs="" poll_secs=5
	local state="" last_log_bucket=-1 bucket=0

	deploy_unit="$(deploy_activation_unit_name "${node}")"
	wait_start_epoch="$(date +%s)"
	max_wait_secs=$((NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS + NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS))

	while :; do
		elapsed_secs="$(($(date +%s) - wait_start_epoch))"
		bucket=$((elapsed_secs / 30))

		if [ "${elapsed_secs}" -ge "${max_wait_secs}" ]; then
			echo "==> ${node}: in-flight deploy activation (${deploy_unit}) did not finish within ${elapsed_secs}s; proceeding with rollback" >&2
			return 0
		fi

		if state="$(deploy_activation_unit_state "${node}" 2>/dev/null)"; then
			case "${state}" in
			active | activating | reloading | deactivating)
				if [ "${bucket}" -ne "${last_log_bucket}" ]; then
					echo "==> ${node}: waiting for in-flight deploy activation (${deploy_unit}, state=${state}) to release lock; elapsed ${elapsed_secs}s" >&2
					last_log_bucket="${bucket}"
				fi
				sleep_for_retry_or_signal "${poll_secs}" || return "$?"
				continue
				;;
			esac
			echo "==> ${node}: in-flight deploy activation settled (state=${state:-none}) after ${elapsed_secs}s; proceeding with rollback" >&2
			return 0
		fi

		# Transport failure: the host is likely still overloaded from activation.
		# Keep waiting until it recovers or the timeout expires.
		if [ "${bucket}" -ne "${last_log_bucket}" ]; then
			echo "==> ${node}: host unreachable while checking in-flight deploy activation (${deploy_unit}); elapsed ${elapsed_secs}s" >&2
			last_log_bucket="${bucket}"
		fi
		sleep_for_retry_or_signal "${poll_secs}" || return "$?"
	done
}

remote_active_nixbot_activation_units() {
	local excluded_unit="$1"
	local raw_units="" line="" unit=""

	raw_units="$(
		run_prepared_root_command_without_control_master \
			"systemctl list-units 'nixbot-switch-to-configuration-*.service' 'nixbot-rollback-to-configuration-*.service' --state=active,activating,reloading,deactivating --all --no-legend --plain 2>/dev/null || true"
	)" || return "$?"

	while IFS= read -r line; do
		[ -n "${line}" ] || continue
		unit="${line%% *}"
		[ -n "${unit}" ] || continue
		[ "${unit}" != "${excluded_unit}" ] || continue
		printf '%s\n' "${line}"
	done <<<"${raw_units}"
}

wait_for_in_flight_nixbot_activation() {
	local node="$1" excluded_unit="$2" label="$3"
	local wait_start_epoch="" elapsed_secs="" max_wait_secs="" poll_secs=5
	local active_units="" last_log_bucket=-1 bucket=0

	[ "${DRY_RUN}" -eq 0 ] || return 0

	wait_start_epoch="$(date +%s)"
	max_wait_secs=$((NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS + NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS))

	while :; do
		elapsed_secs="$(($(date +%s) - wait_start_epoch))"
		bucket=$((elapsed_secs / 30))

		if [ "${elapsed_secs}" -ge "${max_wait_secs}" ]; then
			echo "==> ${node}: other nixbot activation units did not settle within ${elapsed_secs}s; proceeding with ${label}" >&2
			return 0
		fi

		if active_units="$(remote_active_nixbot_activation_units "${excluded_unit}" 2>/dev/null)"; then
			if [ -z "${active_units}" ]; then
				if [ "${elapsed_secs}" -gt 0 ]; then
					echo "==> ${node}: other nixbot activation units settled after ${elapsed_secs}s; proceeding with ${label}" >&2
				fi
				return 0
			fi
			if [ "${bucket}" -ne "${last_log_bucket}" ]; then
				echo "==> ${node}: waiting for other nixbot activation unit(s) before ${label}; elapsed ${elapsed_secs}s" >&2
				echo "${active_units}" >&2
				last_log_bucket="${bucket}"
			fi
			sleep_for_retry_or_signal "${poll_secs}" || return "$?"
			continue
		fi

		if [ "${bucket}" -ne "${last_log_bucket}" ]; then
			echo "==> ${node}: host unreachable while checking other nixbot activation units before ${label}; elapsed ${elapsed_secs}s" >&2
			last_log_bucket="${bucket}"
		fi
		sleep_for_retry_or_signal "${poll_secs}" || return "$?"
	done
}

rollback_host_to_snapshot() {
	local node="$1" snapshot_path="$2" rollback_cmd="" rollback_observer="" rollback_script="" rollback_runner="" rollback_unit="" systemd_run_properties=""
	local post_promote_bootloader_goal=""
	local rollback_rc=0 rollback_start_epoch="" rollback_output="" current_system_path=""

	[ -n "${snapshot_path}" ] || {
		echo "Rollback snapshot is empty for ${node}" >&2
		return 1
	}

	log_host_stage "rollback" "${node}"
	prepare_deploy_context "${node}" || return 1
	rollback_unit="$(rollback_activation_unit_name "${node}")"
	wait_for_in_flight_deploy_activation "${node}" || return "$?"
	wait_for_in_flight_nixbot_activation "${node}" "${rollback_unit}.service" rollback || return "$?"
	if [ "${NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK:-0}" -eq 1 ]; then
		current_system_path="$(read_prepared_current_system_path_for_activation_verification 2>/dev/null || true)"
		if [ -n "${current_system_path}" ] && [ "${current_system_path}" = "${snapshot_path}" ]; then
			echo "==> ${node}: completed deploy already uses rollback snapshot; skipping same-generation activation" >&2
			return 0
		fi
	fi
	post_promote_bootloader_goal="$(activation_post_promote_bootloader_goal "${node}" switch)" || return "$?"
	rollback_script="$(nixbot_activation_command "${snapshot_path}" switch 1 "${post_promote_bootloader_goal}" 0 rollback)"
	rollback_runner="$(nixbot_activation_runner_command "${rollback_script}" "${rollback_unit}")"
	rollback_runner="$(host_local_activation_lock_command "${rollback_runner}")"
	rollback_observer="$(nixbot_activation_observer_command "${rollback_unit}")"
	systemd_run_properties="$(nixbot_activation_systemd_run_properties)"
	printf -v rollback_cmd \
		'env NIXOS_INSTALL_BOOTLOADER=%q systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER -E NIXOS_NO_CHECK --expand-environment=no --collect --no-block --no-ask-password --quiet --service-type=exec %s--unit=%q %s && %s' \
		0 \
		"${systemd_run_properties}" \
		"${rollback_unit}" \
		"${rollback_runner}" \
		"${rollback_observer}"

	echo "${snapshot_path}" >&2
	rollback_start_epoch="$(date +%s)"
	if run_activation_with_progress rollback_output "${node}" rollback "${rollback_unit}" "${rollback_start_epoch}" "${rollback_cmd}"; then
		if ! reconcile_rollback_managed_user_targets "${node}"; then
			echo "==> Rollback activation completed for ${node}, but managed user services did not reconverge" >&2
			return 1
		fi
		return 0
	else
		rollback_rc="$?"
	fi

	report_activation_lock_contention_if_present "${node}" "${rollback_unit}" "${rollback_start_epoch}" "${rollback_output}" || true
	if is_signal_exit_status "${rollback_rc}"; then
		return "${rollback_rc}"
	fi
	if command_output_is_pre_switch_rejection "${rollback_output}"; then
		echo "==> Rollback activation for ${node} was rejected before switching; current generation unchanged" >&2
		return "${rollback_rc}"
	fi
	if ! command_output_is_transport_loss "${rollback_output}" &&
		! transport_status_is_retryable "${rollback_rc}"; then
		return "${rollback_rc}"
	fi

	echo "==> Rollback transport closed for ${node}; verifying target state" >&2
	if verify_rollback_target_state "${node}" "${snapshot_path}" "${rollback_unit}" "${rollback_start_epoch}"; then
		if ! reconcile_rollback_managed_user_targets "${node}"; then
			echo "==> Rollback activation completed for ${node}, but managed user services did not reconverge" >&2
			return 1
		fi
		echo "==> Rollback for ${node} completed despite transport disconnect" >&2
		return 0
	fi

	return "${rollback_rc}"
}

remote_activation_unit_state_is_running() {
	local state="$1"

	case "${state}" in
	active | activating | reloading | deactivating)
		return 0
		;;
	esac
	return 1
}

remote_activation_unit_state_is_unknown() {
	local state="$1"

	[ -z "${state}" ] || [ "${state}" = "unknown" ]
}

remote_activation_unit_state_is_settled() {
	local state="$1"

	case "${state}" in
	inactive | failed)
		return 0
		;;
	esac
	return 1
}

remote_activation_state_log_value() {
	local state="$1"

	if remote_activation_unit_state_is_unknown "${state}"; then
		printf '%s\n' "unknown"
	else
		printf '%s\n' "${state}"
	fi
}

read_prepared_current_system_path_for_activation_verification() {
	local current_path=""

	if ! current_path="$(read_prepared_current_system_path_without_control_master 2>/dev/null)"; then
		return 1
	fi
	extract_nixos_system_path "${current_path}"
}

read_remote_activation_verification_sample() {
	local activation_unit="$1" sample_cmd="" result_file=""

	result_file="${NIXBOT_REMOTE_ACTIVATION_RESULT_DIR:-${REMOTE_NIXBOT_BASE}/activation-results}/${activation_unit}.result"
	# shellcheck disable=SC2016 # remote shell program; expansion happens on the target.
	printf -v sample_cmd \
		'if [ -s %q ]; then marker_running=0; while IFS= read -r marker_line; do [ "$marker_line" != "Result=running" ] || marker_running=1; done < %q; if [ "$marker_running" -eq 1 ]; then cat %q; systemctl show --property=LoadState,ActiveState %q 2>/dev/null || true; else printf "ActiveState=inactive\\n"; cat %q; fi; else systemctl show --property=LoadState,ActiveState,Result,ExecMainStatus %q 2>/dev/null || true; fi; printf "CurrentSystemPath="; %q -f %q 2>/dev/null || true' \
		"${result_file}" \
		"${result_file}" \
		"${result_file}" \
		"${activation_unit}" \
		"${result_file}" \
		"${activation_unit}" \
		"${REMOTE_SYSTEM_BIN_DIR}/readlink" \
		"${REMOTE_CURRENT_SYSTEM_PATH}"
	run_prepared_root_command_without_control_master_with_timeout \
		"${NIXBOT_REMOTE_READ_TIMEOUT_SECS}" \
		"${sample_cmd}"
}

read_remote_activation_log_tail() {
	local activation_unit="$1" log_file="" tail_cmd=""

	log_file="${NIXBOT_REMOTE_ACTIVATION_RESULT_DIR:-${REMOTE_NIXBOT_BASE}/activation-results}/${activation_unit}.log"
	printf -v tail_cmd \
		'if [ -s %q ]; then %q -n 80 -- %q; fi' \
		"${log_file}" \
		"${REMOTE_SYSTEM_BIN_DIR}/tail" \
		"${log_file}"
	run_prepared_root_command_without_control_master_with_timeout \
		"${NIXBOT_REMOTE_READ_TIMEOUT_SECS}" \
		"${tail_cmd}"
}

print_retained_activation_log_tail() {
	local node="$1" activation_unit="$2" operation="$3" log_tail=""

	log_tail="$(read_remote_activation_log_tail "${activation_unit}" 2>/dev/null || true)"
	[ -n "${log_tail}" ] || return 0

	echo "==> Retained ${operation} activation log tail for ${node}:" >&2
	printf '%s\n' "${log_tail}" >&2
}

remote_activation_outcome_property() {
	local outcome="$1" property="$2"

	awk -F= -v property="${property}" '
		$1 == property { sub(/^[^=]*=/, ""); print; found = 1; exit }
		END {
			if (!found && property == "ActiveState" && NR == 1 && index($0, "=") == 0) print $0
		}
	' <<<"${outcome}"
}

remote_activation_outcome_is_success() {
	local outcome="$1" source="" load_state="" result="" exec_main_status=""

	source="$(remote_activation_outcome_property "${outcome}" OutcomeSource)"
	load_state="$(remote_activation_outcome_property "${outcome}" LoadState)"
	result="$(remote_activation_outcome_property "${outcome}" Result)"
	exec_main_status="$(remote_activation_outcome_property "${outcome}" ExecMainStatus)"
	[ "${source}" = marker ] || [ "${load_state}" = loaded ] || return 1
	[ "${result}" = "success" ] && [ "${exec_main_status}" = "0" ]
}

remote_activation_outcome_is_authoritative() {
	local outcome="$1" source="" load_state=""

	source="$(remote_activation_outcome_property "${outcome}" OutcomeSource)"
	load_state="$(remote_activation_outcome_property "${outcome}" LoadState)"
	[ "${source}" = marker ] || [ "${load_state}" = loaded ]
}

remote_activation_sample_current_system_path() {
	local sample="$1" current_path=""

	current_path="$(remote_activation_outcome_property "${sample}" CurrentSystemPath)"
	[ -n "${current_path}" ] || return 1
	extract_nixos_system_path "${current_path}"
}

verify_rollback_target_state() {
	local node="$1" snapshot_path="$2" rollback_unit="$3" rollback_start_epoch="$4"
	local elapsed_secs=0 max_wait_secs=0 poll_secs=5 last_log_bucket=-1 bucket=0
	local remote_current_path="" outcome="" state="" authoritative=0

	max_wait_secs=$((NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS + NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS))

	while :; do
		elapsed_secs="$(($(date +%s) - rollback_start_epoch))"
		bucket=$((elapsed_secs / 30))

		if [ "${elapsed_secs}" -ge "${max_wait_secs}" ]; then
			echo "==> Rollback transport verification for ${node} timed out after ${elapsed_secs}s" >&2
			return 1
		fi

		if prepare_deploy_context "${node}" primary-only >/dev/null 2>&1; then
			outcome="$(read_remote_activation_verification_sample "${rollback_unit}" 2>/dev/null || true)"
			remote_current_path="$(remote_activation_sample_current_system_path "${outcome}" 2>/dev/null || true)"
			state="$(remote_activation_outcome_property "${outcome}" ActiveState)"
			authoritative=0
			remote_activation_outcome_is_authoritative "${outcome}" && authoritative=1
			[ "${authoritative}" -eq 1 ] || state="unknown"
			if [ "${authoritative}" -eq 1 ] && [ -n "${remote_current_path}" ] && [ "${remote_current_path}" = "${snapshot_path}" ]; then
				if remote_activation_unit_state_is_running "${state}"; then
					:
				elif remote_activation_unit_state_is_settled "${state}" && ! remote_activation_outcome_is_success "${outcome}"; then
					echo "==> Rollback activation for ${node} failed after switching to ${snapshot_path} ($(tr '\n' ' ' <<<"${outcome}"))" >&2
					print_retained_activation_log_tail "${node}" "${rollback_unit}" rollback
					return 1
				elif remote_activation_unit_state_is_unknown "${state}"; then
					:
				else
					return 0
				fi
			elif [ "${authoritative}" -eq 1 ] && [ -n "${remote_current_path}" ] && remote_activation_unit_state_is_settled "${state}"; then
				echo "==> Rollback activation for ${node} settled as ${state:-unknown} without switching to ${snapshot_path}" >&2
				print_retained_activation_log_tail "${node}" "${rollback_unit}" rollback
				return 1
			fi
		else
			state="unreachable"
		fi

		if [ "${bucket}" -ne "${last_log_bucket}" ]; then
			echo "==> Rollback transport closed for ${node}; waiting for activation result (elapsed=${elapsed_secs}s state=$(remote_activation_state_log_value "${state}"))" >&2
			last_log_bucket="${bucket}"
		fi
		sleep_for_retry_or_signal "${poll_secs}" || return "$?"
	done
}

verify_deploy_target_state_after_transport_loss() {
	local node="$1" system_path="$2" activation_unit="$3" activation_start_epoch="$4"
	local elapsed_secs=0 max_wait_secs=0 poll_secs=5 last_log_bucket=-1 bucket=0
	local remote_current_path="" outcome="" state="" authoritative=0

	max_wait_secs=$((NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS + NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS))

	while :; do
		elapsed_secs="$(($(date +%s) - activation_start_epoch))"
		bucket=$((elapsed_secs / 30))

		if [ "${elapsed_secs}" -ge "${max_wait_secs}" ]; then
			echo "==> Deploy transport verification for ${node} timed out after ${elapsed_secs}s" >&2
			return 1
		fi

		if prepare_deploy_context "${node}" primary-only >/dev/null 2>&1; then
			outcome="$(read_remote_activation_verification_sample "${activation_unit}" 2>/dev/null || true)"
			remote_current_path="$(remote_activation_sample_current_system_path "${outcome}" 2>/dev/null || true)"
			state="$(remote_activation_outcome_property "${outcome}" ActiveState)"
			authoritative=0
			remote_activation_outcome_is_authoritative "${outcome}" && authoritative=1
			[ "${authoritative}" -eq 1 ] || state="unknown"
			if [ "${authoritative}" -eq 1 ] && [ -n "${remote_current_path}" ] && [ "${remote_current_path}" = "${system_path}" ]; then
				if remote_activation_unit_state_is_running "${state}"; then
					:
				elif remote_activation_unit_state_is_settled "${state}" && ! remote_activation_outcome_is_success "${outcome}"; then
					echo "==> Deploy activation for ${node} failed after switching to ${system_path} ($(tr '\n' ' ' <<<"${outcome}"))" >&2
					print_retained_activation_log_tail "${node}" "${activation_unit}" deploy
					return 1
				elif remote_activation_unit_state_is_unknown "${state}"; then
					:
				else
					return 0
				fi
			fi

			if [ "${authoritative}" -eq 1 ] && [ -n "${remote_current_path}" ] && remote_activation_unit_state_is_settled "${state}"; then
				echo "==> Deploy activation for ${node} settled as ${state:-unknown} without switching to ${system_path}" >&2
				print_retained_activation_log_tail "${node}" "${activation_unit}" deploy
				return 1
			fi
		else
			state="unreachable"
		fi

		if [ "${bucket}" -ne "${last_log_bucket}" ]; then
			echo "==> Deploy transport closed for ${node}; waiting for activation result (elapsed=${elapsed_secs}s state=$(remote_activation_state_log_value "${state}"))" >&2
			last_log_bucket="${bucket}"
		fi
		sleep_for_retry_or_signal "${poll_secs}" || return "$?"
	done
}

rollback_successful_hosts() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	shift 3

	local -a successful_hosts=("$@")
	local rollback_rc=0
	# shellcheck disable=SC2034
	ROLLBACK_OK_HOSTS=()
	# shellcheck disable=SC2034
	ROLLBACK_FAILED_HOSTS=()

	[ "${#successful_hosts[@]}" -gt 0 ] || return 0

	log_section "Phase: Rollback"
	echo "Rolling back ${#successful_hosts[@]} successful host(s) to pre-deploy generations" >&2

	rollback_hosts_to_snapshots \
		"${snapshot_dir}" \
		"${rollback_log_dir}" \
		"${rollback_status_dir}" \
		ROLLBACK_OK_HOSTS \
		ROLLBACK_FAILED_HOSTS \
		"${successful_hosts[@]}" || rollback_rc="$?"

	if [ "${rollback_rc}" -ne 0 ]; then
		echo "Rollback failed for one or more hosts. Check logs under ${rollback_log_dir}" >&2
	fi

	return "${rollback_rc}"
}

run_rollback_job() {
	local node="$1" snapshot_path="$2" status_file="$3" log_file="$4" rc=0

	(
		set +e
		rm -f "${status_file}"
		if run_streamed_host_command rollback "${node}" "${log_file}" rollback_host_to_snapshot "${node}" "${snapshot_path}"; then
			rc=0
		else
			rc="$?"
		fi
		write_status_file "${status_file}" "${rc}"
		exit "${rc}"
	)
}

record_rollback_status() {
	local node="$1" status_file="$2" ok_hosts_name="$3" failed_hosts_name="$4"
	# shellcheck disable=SC2178,SC2034
	local -n rrs_ok_hosts_out_ref="${ok_hosts_name}" rrs_failed_hosts_out_ref="${failed_hosts_name}"
	local status=""

	if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
		append_unique_array_item rrs_failed_hosts_out_ref "${node}"
		return 1
	fi
	if [ "${status}" = "0" ]; then
		append_unique_array_item rrs_ok_hosts_out_ref "${node}"
	else
		append_unique_array_item rrs_failed_hosts_out_ref "${node}"
		is_signal_exit_status "${status}" && return "${status}"
		return 1
	fi

	return 0
}

rollback_host_level_to_snapshots() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	local rollback_ok_hosts_name="$4" rollback_failed_hosts_name="$5"
	shift 5

	local node="" snapshot_file="" snapshot_path="" status_file="" log_file="" active_jobs=0 record_rc=0 rollback_rc=0
	local -a rollback_started_hosts=()

	for node in "$@"; do
		[ -n "${node}" ] || continue
		status_file="$(phase_dir_item_status_file "${rollback_status_dir}" "${node}")"
		log_file="$(phase_dir_item_log_file "${rollback_log_dir}" "${node}")"
		snapshot_file="${snapshot_dir}/${node}.path"

		if ! snapshot_path="$(read_snapshot_system_path_file "${snapshot_file}")"; then
			echo "Rollback unavailable for ${node}: no rollback snapshot recorded" >&2
			write_status_file "${status_file}" "snapshot-missing"
			append_unique_array_item "${rollback_failed_hosts_name}" "${node}"
			rollback_rc=1
			continue
		fi

		if [ "${NIXBOT_PARALLEL_JOBS}" -gt 1 ]; then
			run_rollback_job "${node}" "${snapshot_path}" "${status_file}" "${log_file}" &
			rollback_started_hosts+=("${node}")
			active_jobs=$((active_jobs + 1))
			wait_for_job_slot active_jobs "${NIXBOT_PARALLEL_JOBS}" || return "$?"
			continue
		fi

		run_rollback_job "${node}" "${snapshot_path}" "${status_file}" "${log_file}" || true
		record_rollback_status "${node}" "${status_file}" "${rollback_ok_hosts_name}" "${rollback_failed_hosts_name}" || {
			record_rc="$?"
			is_signal_exit_status "${record_rc}" && return "${record_rc}"
			rollback_rc=1
		}
	done

	if [ "${NIXBOT_PARALLEL_JOBS}" -gt 1 ]; then
		drain_job_slots active_jobs || return "$?"
		for node in "${rollback_started_hosts[@]}"; do
			[ -n "${node}" ] || continue
			status_file="$(phase_dir_item_status_file "${rollback_status_dir}" "${node}")"
			record_rollback_status "${node}" "${status_file}" "${rollback_ok_hosts_name}" "${rollback_failed_hosts_name}" || {
				record_rc="$?"
				is_signal_exit_status "${record_rc}" && return "${record_rc}"
				rollback_rc=1
			}
		done
	fi

	return "${rollback_rc}"
}

rollback_hosts_to_snapshots() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	local rollback_ok_hosts_name="$4" rollback_failed_hosts_name="$5"
	shift 5

	local selected_json="" levels_json="" level_group="" level_index=0 level_rc=0 rollback_rc=0
	local -a host_levels=() level_hosts=()

	[ "$#" -gt 0 ] || return 0

	selected_json="$(bash_args_to_json_array "$@")"
	levels_json="$(selected_host_levels_json "${selected_json}")"
	levels_json="$(capacity_bound_host_levels_json "${levels_json}")"
	mapfile -t host_levels < <(jq -c '.[]' <<<"${levels_json}")

	# Roll back dependency levels in reverse while preserving parallelism within
	# each level. This keeps children/dependents ahead of parent hosts.
	for ((level_index = ${#host_levels[@]} - 1; level_index >= 0; level_index--)); do
		level_group="${host_levels[${level_index}]}"
		mapfile -t level_hosts < <(jq -r '.[]' <<<"${level_group}")
		rollback_host_level_to_snapshots \
			"${snapshot_dir}" \
			"${rollback_log_dir}" \
			"${rollback_status_dir}" \
			"${rollback_ok_hosts_name}" \
			"${rollback_failed_hosts_name}" \
			"${level_hosts[@]}" || {
			level_rc="$?"
			is_signal_exit_status "${level_rc}" && return "${level_rc}"
			rollback_rc="${level_rc}"
		}
	done

	return "${rollback_rc}"
}

rollback_optional_deploy_hosts() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	shift 3

	local node="" rc=0
	local -a admitted_hosts=()

	[ "$#" -gt 0 ] || return 0
	for node in "$@"; do
		if host_deploy_was_rejected_before_switch "${node}"; then
			echo "Optional deploy failed for ${node} during pre-switch checks;" \
				"current generation unchanged, skipping rollback" >&2
			continue
		fi
		if ! host_deploy_requires_rollback "${node}"; then
			echo "Optional deploy failed for ${node} before activation; current generation unchanged, skipping rollback" >&2
			continue
		fi
		echo "Optional deploy failed for ${node}; attempting host-only rollback" >&2
		admitted_hosts+=("${node}")
	done
	[ "${#admitted_hosts[@]}" -gt 0 ] || return 0
	rollback_hosts_to_snapshots \
		"${snapshot_dir}" \
		"${rollback_log_dir}" \
		"${rollback_status_dir}" \
		OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS \
		OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS \
		"${admitted_hosts[@]}" || {
		rc="$?"
		is_signal_exit_status "${rc}" && return "${rc}"
	}
	return 0
}

rollback_failed_deploy_hosts() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	shift 3

	local node=""
	local -a admitted_hosts=()

	[ "$#" -gt 0 ] || return 0
	for node in "$@"; do
		if host_deploy_was_rejected_before_switch "${node}"; then
			echo "deploy failed for ${node} during pre-switch checks; current generation unchanged, skipping rollback" >&2
		elif ! host_deploy_requires_rollback "${node}"; then
			echo "deploy failed for ${node} before activation; current generation unchanged, skipping rollback" >&2
		else
			admitted_hosts+=("${node}")
		fi
	done
	[ "${#admitted_hosts[@]}" -gt 0 ] || return 0
	rollback_failed_hosts \
		"${snapshot_dir}" \
		"${rollback_log_dir}" \
		"${rollback_status_dir}" \
		deploy \
		DEPLOY_FAILED_ROLLBACK_OK_HOSTS \
		DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS \
		"${admitted_hosts[@]}"
}

rollback_failed_health_hosts() {
	local previous_skip_matching_snapshot="${NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK:-0}" rc=0

	NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK=1
	rollback_failed_hosts "$1" "$2" "$3" health HEALTH_FAILED_ROLLBACK_OK_HOSTS HEALTH_FAILED_ROLLBACK_FAILED_HOSTS "${@:4}" || rc="$?"
	NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK="${previous_skip_matching_snapshot}"
	return "${rc}"
}

rollback_failed_hosts() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	local failure_label="$4" rollback_ok_hosts_name="$5" rollback_failed_hosts_name="$6"
	shift 6

	local node="" rc=0

	[ "$#" -gt 0 ] || return 0
	for node in "$@"; do
		echo "${failure_label} failed for ${node}; attempting host-local rollback" >&2
	done
	rollback_hosts_to_snapshots \
		"${snapshot_dir}" \
		"${rollback_log_dir}" \
		"${rollback_status_dir}" \
		"${rollback_ok_hosts_name}" \
		"${rollback_failed_hosts_name}" \
		"$@" || {
		rc="$?"
		is_signal_exit_status "${rc}" && return "${rc}"
	}
	return 0
}

_remote_pre_switch_system_failed_state_reset() {
	local failed_output=""

	failed_output="$(systemctl list-units --failed --no-legend --plain 2>/dev/null || true)"
	if [ -z "${failed_output}" ]; then
		return 0
	fi

	echo "[pre-switch] resetting failed system units:" >&2
	echo "${failed_output}" >&2
	systemctl reset-failed
}

_remote_pre_switch_managed_user_names() {
	local unit_file="" user=""
	for unit_file in /etc/systemd/user/*-managed.target; do
		[ -e "${unit_file}" ] || continue
		user="$(awk -F= '$1 == "ConditionUser" { print $2; exit }' "${unit_file}" 2>/dev/null || true)"
		[ -n "${user}" ] || continue
		case "${user}" in
		!* | *@*) continue ;;
		esac
		printf '%s\n' "${user}"
	done | sort -u
}

_remote_pre_switch_user_manager_bus_ready() {
	local user="$1" uid="$2" gid="$3" runtime_dir="/run/user/$2"

	setpriv --reuid="${uid}" --regid="${gid}" --init-groups \
		env XDG_RUNTIME_DIR="${runtime_dir}" \
		DBUS_SESSION_BUS_ADDRESS="unix:path=${runtime_dir}/bus" \
		systemctl --user show-environment >/dev/null 2>&1
}

_remote_pre_switch_repair_logind_user_managers() {
	local users="" uid="" user="" gid="" attempt=0

	if ! users="$(loginctl list-users --no-legend --no-pager 2>/dev/null)"; then
		echo "[pre-switch] unable to enumerate logind users" >&2
		return 1
	fi

	while read -r uid user _; do
		[[ "${uid}" =~ ^[0-9]+$ ]] || continue
		[ -n "${user}" ] || continue
		gid="$(id -g "${user}" 2>/dev/null || true)"
		if [ -z "${gid}" ]; then
			echo "[pre-switch] user=${user} uid=${uid} account=unavailable" >&2
			return 1
		fi

		if ! systemctl is-active --quiet "user@${uid}.service" 2>/dev/null; then
			echo "[pre-switch] user=${user} manager=inactive action=starting" >&2
			if ! systemctl start "user@${uid}.service"; then
				echo "[pre-switch] user=${user} manager=start-failed" >&2
				return 1
			fi
		fi

		for ((attempt = 0; attempt < 20; attempt++)); do
			if _remote_pre_switch_user_manager_bus_ready "${user}" "${uid}" "${gid}"; then
				break
			fi
			sleep 0.25
		done
		if [ "${attempt}" -eq 20 ]; then
			echo "[pre-switch] user=${user} manager=active bus=unreachable" >&2
			return 1
		fi
	done <<<"${users}"
}

_remote_pre_switch_user_failed_state_report() {
	local units="" user="" uid="" runtime_dir="" bus="" failed_output=""

	units="$(_remote_pre_switch_managed_user_names)"
	if [ -z "${units}" ]; then
		return 0
	fi

	while IFS= read -r user; do
		[ -n "${user}" ] || continue
		uid="$(id -u "${user}" 2>/dev/null || true)"
		[ -n "${uid}" ] || continue
		if ! systemctl is-active --quiet "user@${uid}.service" 2>/dev/null; then
			continue
		fi

		runtime_dir="/run/user/${uid}"
		bus="unix:path=${runtime_dir}/bus"
		failed_output="$(
			setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
				env XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
				systemctl --user list-units --failed --no-legend --plain 2>/dev/null || true
		)"

		if [ -z "${failed_output}" ]; then
			continue
		fi

		echo "[pre-switch] preserving failed user units for ${user} for post-switch reconciliation:" >&2
		echo "${failed_output}" >&2
	done <<EOF_USER_RESET_UNITS
${units}
EOF_USER_RESET_UNITS
}

build_pre_switch_preparation_cmd() {
	emit_remote_function_command \
		$'_remote_pre_switch_system_failed_state_reset\n_remote_pre_switch_repair_logind_user_managers\n_remote_pre_switch_user_failed_state_report' \
		_remote_pre_switch_system_failed_state_reset \
		_remote_pre_switch_managed_user_names \
		_remote_pre_switch_user_manager_bus_ready \
		_remote_pre_switch_repair_logind_user_managers \
		_remote_pre_switch_user_failed_state_report
}

run_pre_switch_preparation() {
	local preparation_cmd=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		return 0
	fi

	preparation_cmd="$(build_pre_switch_preparation_cmd)"
	run_prepared_root_command "${preparation_cmd}"
}

run_candidate_generation_admission() {
	local system_path="$1" admission_cmd="" admission_output="" admission_rc=0

	CANDIDATE_ACQUISITION_DEFERRED=0

	if [ "${DRY_RUN}" -eq 1 ]; then
		return 0
	fi

	admission_cmd="$(
		nixbot_generation_admission_command "${system_path}" "${GOAL}" normal 1
	)" || return "$?"
	if admission_output="$(run_prepared_root_command "${admission_cmd}")"; then
		admission_rc=0
	else
		admission_rc="$?"
	fi
	if [ "${admission_rc}" -ne 0 ]; then
		[ -z "${admission_output}" ] || printf '%s\n' "${admission_output}"
		return "${admission_rc}"
	fi
	case "${admission_output}" in
	*"nixbot-candidate-acquisition=deferred"*)
		CANDIDATE_ACQUISITION_DEFERRED=1
		return 0
		;;
	esac
	[ -z "${admission_output}" ] || printf '%s\n' "${admission_output}"
	return 0
}

command_failure_is_host_key_verification() {
	local output_path="$1"

	[ -s "${output_path}" ] || return 1

	command_output_is_host_key_verification "$(<"${output_path}")"
}

command_output_is_host_key_verification() {
	local output="$1"

	[ -n "${output}" ] || return 1

	grep -Eq \
		"REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed|WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED|Offending .* key in " \
		<<<"${output}"
}

command_output_is_transport_loss() {
	local output="$1"

	[ -n "${output}" ] || return 1
	if command_output_is_host_key_verification "${output}"; then
		return 1
	fi

	grep -Eq \
		"failed to start SSH connection|mux_client_request_session|kex_exchange_identification|ssh_exchange_identification|Connection reset by peer|Connection closed by remote host|Connection closed by .* port [0-9]+|Received disconnect|client_loop: send disconnect: Broken pipe|Broken pipe|Bad file descriptor|stdio forwarding failed|Connection timed out|No route to host" \
		<<<"${output}"
}

command_output_is_pre_admission_ssh_failure() {
	local output="$1"

	[ -n "${output}" ] || return 1
	if command_output_is_host_key_verification "${output}"; then
		return 1
	fi

	grep -Eq \
		"Connection timed out during banner exchange|ssh: connect to host .* port [0-9]+: (Connection refused|Connection timed out|No route to host|Network is unreachable)|kex_exchange_identification|ssh_exchange_identification" \
		<<<"${output}"
}

command_output_is_pre_switch_rejection() {
	local output="$1"

	[ -n "${output}" ] || return 1
	grep -Eq '(^|[[:space:]])\[generation-admission\] rejected-before-switch($|[[:space:]])|Pre-switch checks failed' <<<"${output}"
}

command_failure_is_transport_loss() {
	local output_path="$1"

	[ -s "${output_path}" ] || return 1
	command_output_is_transport_loss "$(<"${output_path}")"
}

remote_store_failure_is_transport_loss() {
	local output_path="$1"

	command_failure_is_transport_loss "${output_path}" && return 0

	[ -s "${output_path}" ] || return 1
	grep -Eq "Nix daemon disconnected unexpectedly|cannot connect to socket at .*nix/daemon-socket/socket" "${output_path}"
}

start_remote_build_heartbeat() {
	local retry_label="$1" interval="${NIXBOT_BUILD_HEARTBEAT_SECS}" start_seconds="${SECONDS}"

	case "${retry_label}" in
	"Remote build on "*) ;;
	*) return 1 ;;
	esac
	[ "${interval}" -gt 0 ] || return 1

	(
		while sleep "${interval}"; do
			echo "${retry_label} still running ($((SECONDS - start_seconds))s)" >&2
		done
	) >/dev/null &
	printf '%s\n' "$!"
}

stop_remote_build_heartbeat() {
	local heartbeat_pid="${1:-}"

	[ -n "${heartbeat_pid}" ] || return 0
	terminate_pid_tree "${heartbeat_pid}" TERM
	wait "${heartbeat_pid}" 2>/dev/null || true
}

_remote_activation_filter_user_units() {
	awk '!($0 ~ /\[systemd-run\].*podman.*healthcheck run / || $0 ~ /\.podman-wrapped healthcheck run /)'
}

_remote_managed_user_names() {
	local unit_file="" user=""
	for unit_file in /etc/systemd/user/*-managed.target; do
		[ -e "${unit_file}" ] || continue
		user="$(awk -F= '$1 == "ConditionUser" { print $2; exit }' "${unit_file}" 2>/dev/null || true)"
		[ -n "${user}" ] || continue
		case "${user}" in
		!* | *@*) continue ;;
		esac
		printf '%s\n' "${user}"
	done | sort -u
}

_remote_reconcile_managed_user_targets() {
	local unit_file="" managed_unit="" user="" uid="" runtime_dir="" home="" wants="" wanted_unit=""
	local start_status=0 user_failed=0 failed=0
	local -a ready_targets=()

	for unit_file in /etc/systemd/user/*-managed.target; do
		[ -e "${unit_file}" ] || continue
		managed_unit="${unit_file##*/}"
		user="$(awk -F= '$1 == "ConditionUser" { print $2; exit }' "${unit_file}" 2>/dev/null || true)"
		[ -n "${user}" ] || continue
		case "${user}" in
		!* | *@*) continue ;;
		esac

		uid="$(id -u "${user}" 2>/dev/null || true)"
		[ -n "${uid}" ] || {
			echo "[rollback-converge] user=${user} error=missing-user" >&2
			return 1
		}
		runtime_dir="/run/user/${uid}"
		home="$(getent passwd "${user}" 2>/dev/null | awk -F: '{print $6}')"
		if ! systemctl start "user@${uid}.service"; then
			echo "[rollback-converge] user=${user} error=user-manager-start-failed" >&2
			return 1
		fi
		if ! wants="$(runuser -u "${user}" -- env HOME="${home:-/}" XDG_RUNTIME_DIR="${runtime_dir}" \
			systemctl --user show "${managed_unit}" --property=Wants --value 2>/dev/null)"; then
			echo "[rollback-converge] user=${user} unit=${managed_unit} error=wants-query-failed" >&2
			return 1
		fi

		ready_targets=()
		for wanted_unit in ${wants}; do
			case "${wanted_unit}" in
			*-ready.target)
				if ! runuser -u "${user}" -- env HOME="${home:-/}" XDG_RUNTIME_DIR="${runtime_dir}" \
					systemctl --user is-active --quiet "${wanted_unit}"; then
					ready_targets+=("${wanted_unit}")
				fi
				;;
			esac
		done
		[ "${#ready_targets[@]}" -gt 0 ] || continue

		printf '[rollback-converge] user=%s action=starting count=%s units="%s"\n' \
			"${user}" "${#ready_targets[@]}" "$(
				IFS=,
				echo "${ready_targets[*]}"
			)" >&2
		start_status=0
		user_failed=0
		if ! runuser -u "${user}" -- env HOME="${home:-/}" XDG_RUNTIME_DIR="${runtime_dir}" \
			systemctl --user start "${ready_targets[@]}"; then
			start_status=1
		fi
		for wanted_unit in "${ready_targets[@]}"; do
			if ! runuser -u "${user}" -- env HOME="${home:-/}" XDG_RUNTIME_DIR="${runtime_dir}" \
				systemctl --user is-active --quiet "${wanted_unit}"; then
				echo "[rollback-converge] user=${user} unit=${wanted_unit} error=not-active" >&2
				user_failed=1
				failed=1
			fi
		done
		if [ "${start_status}" -ne 0 ] && [ "${user_failed}" -eq 0 ]; then
			echo "[rollback-converge] user=${user} error=ready-target-start-failed-without-inactive-target" >&2
			failed=1
		fi
	done
	return "${failed}"
}

reconcile_rollback_managed_user_targets() {
	local node="$1" command=""

	command="$(emit_remote_function_command \
		"_remote_reconcile_managed_user_targets" \
		_remote_reconcile_managed_user_targets)"
	if run_prepared_root_command_without_control_master "${command}"; then
		return 0
	fi
	echo "==> ${node}: failed to reconverge managed user targets after rollback" >&2
	return 1
}

_remote_health_check_expected_user_units() {
	local user="$1" held_units="${2:-}" held_unit=""
	local helper="${NIXBOT_PODMAN_COMPOSE_CONTROL:-/run/current-system/sw/bin/podman-composectl}"
	local -a args=(expected-units "${user}")

	[ -x "${helper}" ] || {
		echo "missing podman compose control helper: ${helper}" >&2
		return 1
	}
	while IFS= read -r held_unit; do
		[ -n "${held_unit}" ] || continue
		args+=(--exclude-unit "${held_unit}")
	done <<<"${held_units}"
	"${helper}" "${args[@]}"
}

_remote_health_check_expected_runtime() {
	local user="$1" held_units="${2:-}" held_unit=""
	local helper="${NIXBOT_PODMAN_COMPOSE_CONTROL:-/run/current-system/sw/bin/podman-composectl}"
	local -a args=(expected-runtime "${user}")

	[ -x "${helper}" ] || {
		echo "missing podman compose control helper: ${helper}" >&2
		return 1
	}
	while IFS= read -r held_unit; do
		[ -n "${held_unit}" ] || continue
		args+=(--exclude-unit "${held_unit}")
	done <<<"${held_units}"
	"${helper}" "${args[@]}"
}

_remote_health_check_held_user_units() {
	local agent="${NIXBOT_HOST_AGENT:-/run/current-system/sw/bin/abird-host-agent}" output=""

	[ -x "${agent}" ] || return 0
	if ! output="$("${agent}" --json hold list)"; then
		echo "[health-check] unable to query durable host-agent holds" >&2
		return 1
	fi
	if ! jq -e '
		.ok == true
		and .operation == "hold_list"
		and (.result.holds | type == "array")
	' >/dev/null <<<"${output}"; then
		echo "[health-check] invalid durable host-agent hold response" >&2
		return 1
	fi
	jq -r '
		.result.holds[]
		| .services[]?
		| select(.scope == "user" and (.user | type == "string") and (.unit | type == "string"))
		| [.user, .unit]
		| @tsv
	' <<<"${output}" | sort -u
}

_remote_health_check_deferred_resources() {
	local host="${1:-}"
	local agent="${NIXBOT_HOST_AGENT:-/run/current-system/sw/bin/abird-host-agent}" output=""

	if [[ ! "${host}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]]; then
		echo "[health-check] deferred-resource evidence requires an exact Nixbot host identity" >&2
		return 1
	fi

	[ -x "${agent}" ] || return 0
	if ! output="$("${agent}" --json status)"; then
		echo "[health-check] unable to query deferred host-agent resources" >&2
		return 1
	fi
	if ! jq -e '
		.ok == true
		and .operation == "agent_status"
		and (.result | type == "object")
	' >/dev/null <<<"${output}"; then
		echo "[health-check] invalid deferred host-agent resource response" >&2
		return 1
	fi
	# Generations predating granular deferral cannot have produced deferral
	# evidence. Keep rolling deployment compatible, but require the base deferral
	# contract as soon as the agent advertises status schema version 2. Schema
	# version 3 additionally requires resource state and binds the status and each
	# deferral to its deployed configuration and immutable transaction identity.
	if ! jq -e '.result | has("status_schema_version")' >/dev/null <<<"${output}"; then
		return 0
	fi
	if ! jq -e '
		.result.status_schema_version as $status_schema_version
		| ($status_schema_version == 2 or $status_schema_version == 3)
		and (if $status_schema_version == 3
		     then (.result.configuration_revision | type == "string")
		          and (.result.configuration_revision | length > 0)
		     else true
		     end)
		and (.result.deferred_resources.count | type == "number")
		and (.result.deferred_resources.resources | type == "array")
		and .result.deferred_resources.count == (.result.deferred_resources.resources | length)
		and ((.result.deferred_resources.resources | map(.resource) | unique | length)
		     == (.result.deferred_resources.resources | length))
		and all(.result.deferred_resources.resources[];
			(.resource | type == "string")
			and (if $status_schema_version == 3
			     then (.state | type == "string")
			          and (.transaction_id | type == "string")
			          and (.transaction_id | length > 0)
			          and (.projection_id | type == "string")
			          and (.projection_id | length > 0)
			     else true
			     end)
				and (.reason | type == "string")
				and (.generation | type == "number")
				and (.generation >= 0)
				and (.generation == (.generation | floor))
				and ((has("detail") | not) or .detail == null or (.detail | type == "string"))
				and .isolated == true)
	' >/dev/null <<<"${output}"; then
		echo "[health-check] invalid or unsafe deferred host-agent resource response" >&2
		return 1
	fi
	jq -c --arg host "${host}" '
		.result.status_schema_version as $status_schema_version
		|
		.result.deferred_resources.resources[]
		| {
			schema_version: 1,
			operation: "host_agent_generation_evidence",
			result: ({
				kind: "resource-deferred",
				domain: "desired-resource-state",
				host: $host,
				transaction_id: (if $status_schema_version == 3 then .transaction_id else null end),
				projection_id: (if $status_schema_version == 3 then .projection_id else null end),
				resource: .resource,
				status: "deferred-held",
				state: .state,
				generation: .generation,
				reason: .reason,
				detail: .detail,
				isolated: .isolated
			} | with_entries(select(.value != null)))
		}
	' <<<"${output}" | sort -u
}

_remote_health_check_pending_start_job_for_unit() {
	local expected_unit="$1"

	awk -v expected_unit="${expected_unit}" '
		$2 == expected_unit &&
			($3 == "start" || $3 == "restart" ||
				$3 == "try-restart" || $3 == "reload-or-start") &&
			($4 == "waiting" || $4 == "running") {
				printf "id=%s type=%s state=%s\n", $1, $3, $4
				found = 1
				exit
			}
		END { exit found ? 0 : 1 }
	'
}

_remote_health_check_user_unit_state() {
	local user="$1" runtime_dir="$2" bus="$3" unit="$4"

	setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
		env XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
		systemctl --user show \
		--property=LoadState,ActiveState,SubState,NeedDaemonReload \
		"${unit}" 2>/dev/null || true
}

_remote_health_check_record_user_unit_timeout() {
	local user="$1" runtime_dir="$2" bus="$3" unit="$4" timeout=""

	timeout="$(
		setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
			env XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
			systemctl --user show --property=Environment --value "${unit}" 2>/dev/null |
			grep -Eo 'NIXBOT_TIMEOUT_READY_SECONDS=[0-9]+' |
			sed -n '1s/^[^=]*=//p'
	)" || true
	case "${timeout}" in
	"" | *[!0-9]* | 0) return 0 ;;
	esac

	NIXBOT_HEALTH_SETTLING_TIMEOUT_UNIT_COUNT="$((${NIXBOT_HEALTH_SETTLING_TIMEOUT_UNIT_COUNT:-0} + 1))"
	if [ "${timeout}" -gt "${NIXBOT_HEALTH_SETTLING_TIMEOUT_SECONDS:-0}" ]; then
		NIXBOT_HEALTH_SETTLING_TIMEOUT_SECONDS="${timeout}"
	fi
}

_remote_activation_progress_probe() {
	local node="$1" unit="$2" started_at="$3"
	local now="" elapsed=0 active="" sub="" result="" main_pid="" jobs=""
	local failed="" managed_users="" managed_user=""
	local managed_uid="" managed_runtime="" managed_home="" user_units="" user_jobs=""

	now="$(date +%s)"
	elapsed=$((now - started_at))
	active="$(systemctl show "${unit}" --property=ActiveState --value 2>/dev/null || true)"
	sub="$(systemctl show "${unit}" --property=SubState --value 2>/dev/null || true)"
	result="$(systemctl show "${unit}" --property=Result --value 2>/dev/null || true)"
	main_pid="$(systemctl show "${unit}" --property=MainPID --value 2>/dev/null || true)"
	printf '[activation] %s: unit=%s elapsed=%ss state=%s/%s result=%s main_pid=%s\n' "${node}" "${unit}" "${elapsed}" "${active:-unknown}" "${sub:-unknown}" "${result:-unknown}" "${main_pid:-0}"
	jobs="$(systemctl list-jobs --no-legend --plain 2>/dev/null | head -5 || true)"
	if [ -n "${jobs}" ]; then
		printf '[activation] %s: active systemd jobs:\n%s\n' "${node}" "${jobs}"
	else
		printf '[activation] %s: no active systemd jobs; waiting for activation process or remote systemd-run timeout\n' "${node}"
	fi
	failed="$(systemctl --failed --no-legend --plain 2>/dev/null | head -5 || true)"
	if [ -n "${failed}" ]; then
		printf '[activation] %s: failed system units:\n%s\n' "${node}" "${failed}"
	fi
	managed_users="$(_remote_managed_user_names)"
	while IFS= read -r managed_user; do
		[ -n "${managed_user}" ] || continue
		managed_uid="$(id -u "${managed_user}" 2>/dev/null || true)"
		[ -n "${managed_uid}" ] || continue
		managed_runtime="/run/user/${managed_uid}"
		[ -d "${managed_runtime}" ] || continue
		managed_home="$(getent passwd "${managed_user}" 2>/dev/null | awk -F: '{print $6}')"
		user_jobs="$(
			runuser -u "${managed_user}" -- env HOME="${managed_home:-/}" XDG_RUNTIME_DIR="${managed_runtime}" \
				systemctl --user list-jobs --no-legend --plain 2>/dev/null |
				head -8 || true
		)"
		user_units="$(
			runuser -u "${managed_user}" -- env HOME="${managed_home:-/}" XDG_RUNTIME_DIR="${managed_runtime}" \
				systemctl --user list-units --type=service,target --state=activating,deactivating,reloading --no-legend --plain 2>/dev/null |
				_remote_activation_filter_user_units |
				head -8 || true
		)"
		if [ -n "${user_units}" ]; then
			printf '[activation] %s: pending user units for %s:\n%s\n' "${node}" "${managed_user}" "${user_units}"
		fi
		if [ -n "${user_jobs}" ]; then
			printf '[activation] %s: active user jobs for %s:\n%s\n' "${node}" "${managed_user}" "${user_jobs}"
		fi
	done <<<"${managed_users}"
}

activation_progress_probe_script() {
	local node="$1" unit="$2" started_at="$3" invoke_cmd=""

	printf -v invoke_cmd '_remote_activation_progress_probe %q %q %q' \
		"${node}" \
		"${unit}" \
		"${started_at}"
	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_activation_filter_user_units \
		_remote_managed_user_names \
		_remote_activation_progress_probe
}

start_activation_progress_heartbeat() {
	local -n saph_pid_out_ref="$1"
	local node="$2" unit="$3" started_at="$4" label="$5"
	local interval="${NIXBOT_ACTIVATION_HEARTBEAT_SECS}" probe_script=""

	saph_pid_out_ref=""
	[ "${interval}" -gt 0 ] || return 1
	probe_script="$(activation_progress_probe_script "${node}" "${unit}" "${started_at}")"

	(
		local remaining=0
		trap 'exit 0' TERM INT
		while :; do
			remaining="${interval}"
			while [ "${remaining}" -gt 0 ]; do
				sleep 1 &
				wait "$!" || exit 0
				remaining=$((remaining - 1))
			done
			if ! run_prepared_root_command_without_control_master "${probe_script}" >&2; then
				echo "[activation] ${node}: ${label} heartbeat probe failed; activation may still be running" >&2
			fi
		done
	) >/dev/null &
	# shellcheck disable=SC2034
	saph_pid_out_ref="$!"
}

stop_activation_progress_heartbeat() {
	local heartbeat_pid="${1:-}"

	[ -n "${heartbeat_pid}" ] || return 0
	terminate_pid_tree "${heartbeat_pid}" TERM
	wait "${heartbeat_pid}" 2>/dev/null || true
}

run_activation_with_progress() {
	# shellcheck disable=SC2034
	local output_out_name="$1" node="$2" label="$3" unit="$4" started_at="$5" command="$6"
	local heartbeat_pid="" rc=0

	start_activation_progress_heartbeat heartbeat_pid "${node}" "${unit}" "${started_at}" "${label}" || true
	if run_with_combined_stream_capture "${output_out_name}" run_prepared_root_command_without_control_master "${command}"; then
		rc=0
	else
		rc="$?"
	fi
	stop_activation_progress_heartbeat "${heartbeat_pid}"
	return "${rc}"
}

restore_saved_trap() {
	local signal_name="$1" saved_trap="$2"

	if [ -n "${saved_trap}" ]; then
		eval "${saved_trap}"
	else
		trap - "${signal_name}"
	fi
}

restore_saved_trap_after_signal() {
	local signal_name="$1" saved_trap="$2"

	if [ -n "${saved_trap}" ]; then
		eval "${saved_trap}"
	else
		trap : "${signal_name}"
	fi
}

mark_supervised_command_interrupted() {
	local exit_status="$1"

	NIXBOT_SUPERVISED_COMMAND_INTERRUPTED_STATUS="${exit_status}"
	NIXBOT_KEEP_DIAG_DIR=1
	[ -z "${heartbeat_pid:-}" ] || kill "${heartbeat_pid}" 2>/dev/null || true
	[ -z "${command_pid:-}" ] || terminate_pid_tree "${command_pid}" TERM
}

run_supervised_stdout_capture() {
	# shellcheck disable=SC2034
	local -n rssc_output_out_ref="$1"
	local stderr_path="${2:-}"
	shift 2
	local rssc_captured="" command_pid="" rc=0 saved_int_trap="" saved_term_trap="" stdout_path=""
	local NIXBOT_SUPERVISED_COMMAND_INTERRUPTED_STATUS=""

	ensure_tmp_dir
	stdout_path="$(tmp_runtime_mktemp stdout "command.stdout.XXXXXX")"
	: >"${stdout_path}"
	saved_int_trap="$(trap -p INT || true)"
	saved_term_trap="$(trap -p TERM || true)"
	trap 'mark_supervised_command_interrupted 130' INT
	trap 'mark_supervised_command_interrupted 143' TERM

	if [ -n "${stderr_path}" ]; then
		"$@" >"${stdout_path}" 2> >(tee "${stderr_path}" >&2) &
	else
		"$@" >"${stdout_path}" &
	fi
	command_pid="$!"
	if [ -n "${NIXBOT_SUPERVISED_COMMAND_INTERRUPTED_STATUS}" ]; then
		terminate_pid_tree "${command_pid}" TERM
	fi

	if wait "${command_pid}"; then
		rc=0
	else
		rc="$?"
	fi

	rssc_captured="$(<"${stdout_path}")"
	# shellcheck disable=SC2034
	rssc_output_out_ref="${rssc_captured}"
	rm -f "${stdout_path}"

	if [ -n "${NIXBOT_SUPERVISED_COMMAND_INTERRUPTED_STATUS}" ] ||
		is_signal_exit_status "${rc}"; then
		restore_saved_trap_after_signal INT "${saved_int_trap}"
		restore_saved_trap_after_signal TERM "${saved_term_trap}"
		return "${NIXBOT_SUPERVISED_COMMAND_INTERRUPTED_STATUS:-${rc}}"
	fi

	restore_saved_trap INT "${saved_int_trap}"
	restore_saved_trap TERM "${saved_term_trap}"
	return "${rc}"
}

run_supervised_combined_capture() {
	# shellcheck disable=SC2034
	local -n rscc_output_out_ref="$1"
	shift
	local rscc_captured=""

	if run_supervised_stdout_capture rscc_captured "" run_with_combined_output "$@"; then
		# shellcheck disable=SC2034
		rscc_output_out_ref="${rscc_captured}"
		return 0
	fi
	local rc="$?"
	# shellcheck disable=SC2034
	rscc_output_out_ref="${rscc_captured}"
	return "${rc}"
}

run_with_combined_stream_capture() {
	# shellcheck disable=SC2034
	local -n rwcsc_output_out_ref="$1"
	shift
	local rwcsc_tmp_dir="" rwcsc_tmp_file="" rwcsc_fifo="" rwcsc_tee_pid="" rwcsc_rc=0

	rwcsc_output_out_ref=""
	rwcsc_tmp_dir="$(mktemp -d)"
	rwcsc_tmp_file="${rwcsc_tmp_dir}/output"
	rwcsc_fifo="${rwcsc_tmp_dir}/stream"
	: >"${rwcsc_tmp_file}"
	if ! mkfifo "${rwcsc_fifo}"; then
		rm -f "${rwcsc_tmp_file}"
		rmdir "${rwcsc_tmp_dir}" 2>/dev/null || true
		return 1
	fi

	tee "${rwcsc_tmp_file}" <"${rwcsc_fifo}" &
	rwcsc_tee_pid="$!"
	if run_with_combined_output "$@" >"${rwcsc_fifo}"; then
		rwcsc_rc=0
	else
		rwcsc_rc="$?"
	fi
	wait "${rwcsc_tee_pid}" || true

	# shellcheck disable=SC2034
	rwcsc_output_out_ref="$(cat "${rwcsc_tmp_file}" 2>/dev/null || true)"
	rm -f "${rwcsc_tmp_file}" "${rwcsc_fifo}"
	rmdir "${rwcsc_tmp_dir}" 2>/dev/null || true
	return "${rwcsc_rc}"
}

run_remote_store_command_with_retry() {
	# shellcheck disable=SC2034
	local -n rrsc_output_out_ref="$1"
	local retry_label="$2" nix_sshopts="$3" recovery_node="$4" recovery_path="$5"
	shift 5
	local attempt=1 rc=0 retry_sleep_secs=0 output_path="" captured="" heartbeat_pid=""
	[ "${1:-}" = -- ] || return 2
	shift
	REMOTE_STORE_FAILURE_TRANSPORT_LOSS=0

	ensure_tmp_dir
	output_path="$(tmp_runtime_mktemp stderr "remote-store.stderr.XXXXXX")"

	while :; do
		if [ -n "${recovery_path}" ]; then
			if ensure_remote_build_output_available "${recovery_node}" "${recovery_path}"; then
				:
			else
				rc="$?"
				rm -f "${output_path}"
				return "${rc}"
			fi
		fi
		: >"${output_path}"
		heartbeat_pid="$(start_remote_build_heartbeat "${retry_label}" || true)"
		if run_supervised_stdout_capture \
			captured \
			"${output_path}" \
			run_nix_with_optional_sshopts \
			"${nix_sshopts}" \
			"$@"; then
			stop_remote_build_heartbeat "${heartbeat_pid}"
			# shellcheck disable=SC2034
			rrsc_output_out_ref="${captured}"
			rm -f "${output_path}"
			return 0
		else
			rc="$?"
		fi
		stop_remote_build_heartbeat "${heartbeat_pid}"
		# shellcheck disable=SC2034
		rrsc_output_out_ref="${captured}"

		if is_signal_exit_status "${rc}"; then
			rm -f "${output_path}"
			return "${rc}"
		fi

		if [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ] ||
			{ [ -z "${recovery_path}" ] && ! remote_store_failure_is_transport_loss "${output_path}"; }; then
			# Callers cannot see ssh stderr (it lands in output_path, not the
			# captured stdout), so they read this verdict for the routing hint.
			if command_failure_is_transport_loss "${output_path}"; then
				REMOTE_STORE_FAILURE_TRANSPORT_LOSS=1
			fi
			rm -f "${output_path}"
			return "${rc}"
		fi

		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		if [ -n "${recovery_path}" ]; then
			echo "${retry_label} unavailable; revalidating ${recovery_node} and retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		else
			echo "${retry_label} transport unavailable; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		fi
		sleep_for_retry_or_signal "${retry_sleep_secs}" || {
			rc="$?"
			rm -f "${output_path}"
			return "${rc}"
		}
	done
}

require_remote_build_cache_for_deploy() {
	require_build_host_cache_config "${BUILD_HOST}"
}

_remote_pre_activation_podman_image_pulls() {
	local system_path="$1" plan="" runner=""

	plan="${system_path}/share/podman-compose/image-pulls.json"
	runner="${system_path}/sw/bin/podman-compose-image-pull-all"

	if [ ! -e "${plan}" ] && [ ! -x "${runner}" ]; then
		return 0
	fi
	if [ ! -s "${plan}" ]; then
		return 0
	fi
	if [ ! -x "${runner}" ]; then
		echo "podman compose image-pull plan exists but runner is missing: ${runner}" >&2
		return 1
	fi

	echo "[prefetch-podman-image] start" >&2
	ABIRD_ACQUIRE_PROGRESS=1 NIX_PODMAN_COMPOSE_IMAGE_PULL_PLAN="${plan}" "${runner}"
}

build_pre_activation_podman_image_pulls_cmd() {
	local system_path="$1" invoke_cmd=""

	printf -v invoke_cmd '_remote_pre_activation_podman_image_pulls %q' "${system_path}"
	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_pre_activation_podman_image_pulls
}

run_pre_activation_podman_image_pulls() {
	local node="$1" system_path="$2" pull_cmd=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		echo "[prefetch-podman-image] skipped node=${node} reason=dry-run" >&2
		return 0
	fi
	if [ "${CANDIDATE_ACQUISITION_DEFERRED:-0}" -eq 1 ]; then
		echo "[prefetch-podman-image] deferred node=${node} reason=first-activation" >&2
		return 0
	fi

	pull_cmd="$(build_pre_activation_podman_image_pulls_cmd "${system_path}")"
	run_prepared_root_command_with_retry \
		"Prefetch Podman images on ${node}" \
		"${pull_cmd}"
}

_remote_pre_activation_ai_model_prefetch() {
	local system_path="$1" runner=""

	runner="${system_path}/sw/bin/ai-model-prefetch-all"

	if [ ! -x "${runner}" ]; then
		return 0
	fi

	ABIRD_ACQUIRE_PROGRESS=1 "${runner}"
}

build_pre_activation_ai_model_prefetch_cmd() {
	local system_path="$1" invoke_cmd=""

	printf -v invoke_cmd '_remote_pre_activation_ai_model_prefetch %q' "${system_path}"
	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_pre_activation_ai_model_prefetch
}

run_pre_activation_ai_model_prefetch() {
	local node="$1" system_path="$2" prefetch_cmd=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		echo "[prefetch-ai-model] skipped node=${node} reason=dry-run" >&2
		return 0
	fi
	if [ "${CANDIDATE_ACQUISITION_DEFERRED:-0}" -eq 1 ]; then
		echo "[prefetch-ai-model] deferred node=${node} reason=first-activation" >&2
		return 0
	fi

	prefetch_cmd="$(build_pre_activation_ai_model_prefetch_cmd "${system_path}")"
	run_prepared_root_command_with_retry \
		"Prefetch AI models on ${node}" \
		"${prefetch_cmd}"
}

candidate_lease_key() {
	local node="$1" run_identity=""

	run_identity="${RUNTIME_WORK_DIR:-${NIXBOT_DIAG_DIR:-nixbot}}"
	printf '%s' "${run_identity}:${node}" | sha256sum | cut -d ' ' -f 1
}

# Native fleet implements the same target-side lease protocol in
# acquire_candidate_lease_command/release_candidate_lease_command. Shell hashes
# its per-run runtime directory with the host; native hashes its stable
# invocation ID with the host.
build_candidate_lease_cmd() {
	local action="$1" node="$2" system_path="$3" lease_key=""

	lease_key="$(candidate_lease_key "${node}")"
	printf 'set -Eeuo pipefail\n'
	printf 'lease_key=%q\n' "${lease_key}"
	printf 'system_path=%q\n' "${system_path}"
	case "${action}" in
	acquire)
		cat <<'EOF_ACQUIRE_CANDIDATE_LEASE'
lease_dir=/run/nixbot/acquired-candidates
lease_path="${lease_dir}/${lease_key}"
[ -d "${system_path}" ] || {
	echo "acquired candidate is unavailable: ${system_path}" >&2
	exit 1
}
mkdir -p -- "${lease_dir}"
if [ -L "${lease_path}" ]; then
	[ "$(readlink -- "${lease_path}")" = "${system_path}" ]
elif [ -e "${lease_path}" ]; then
	echo "candidate lease path is not a symlink: ${lease_path}" >&2
	exit 1
else
	/run/current-system/sw/bin/nix-store \
		--add-root "${lease_path}" \
		--indirect \
		-r "${system_path}" >/dev/null
	[ "$(readlink -- "${lease_path}")" = "${system_path}" ]
fi
EOF_ACQUIRE_CANDIDATE_LEASE
		;;
	release)
		cat <<'EOF_RELEASE_CANDIDATE_LEASE'
lease_dir=/run/nixbot/acquired-candidates
lease_path="${lease_dir}/${lease_key}"
if [ ! -e "${lease_path}" ] && [ ! -L "${lease_path}" ]; then
	exit 0
fi
[ -L "${lease_path}" ] || {
	echo "candidate lease path is not a symlink: ${lease_path}" >&2
	exit 1
}
[ "$(readlink -- "${lease_path}")" = "${system_path}" ] || {
	echo "candidate lease no longer names the acquired generation: ${lease_path}" >&2
	exit 1
}
rm -f -- "${lease_path}"
rmdir -- "${lease_dir}" 2>/dev/null || true
rmdir -- /run/nixbot 2>/dev/null || true
EOF_RELEASE_CANDIDATE_LEASE
		;;
	*)
		die "Unsupported candidate lease action: ${action}"
		;;
	esac
}

set_candidate_lease() {
	local action="$1" node="$2" system_path="$3" command=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		echo "DRY-RUN: skipping ${action} candidate lease on ${node}: ${system_path}" >&2
		return 0
	fi
	command="$(build_candidate_lease_cmd "${action}" "${node}" "${system_path}")" || return "$?"
	run_prepared_root_command_with_retry \
		"${action^} candidate lease on ${node}" \
		"${command}"
}

activate_prepared_system_path() {
	local node="$1" system_path="$2" activate_cmd="" activation_observer="" activation_script="" activation_runner="" activation_unit="" systemd_run_properties=""
	local post_promote_bootloader_goal="" persist_profile=0
	local activation_rc=0 activation_start_epoch="" activation_output=""
	local attempt=1 retry_sleep_secs=0

	if activation_goal_persists_profile "${GOAL}"; then
		persist_profile=1
	fi
	post_promote_bootloader_goal="$(activation_post_promote_bootloader_goal "${node}" "${GOAL}")" || return "$?"
	activation_script="$(nixbot_activation_command "${system_path}" "${GOAL}" "${persist_profile}" "${post_promote_bootloader_goal}" "${RESTART_MANAGED}")"
	systemd_run_properties="$(nixbot_activation_systemd_run_properties)"

	echo "${system_path}" >&2
	while :; do
		activation_unit="$(deploy_activation_attempt_unit_name "${node}" "${attempt}")"
		activation_runner="$(nixbot_activation_runner_command "${activation_script}" "${activation_unit}")"
		activation_runner="$(host_local_activation_lock_command "${activation_runner}")"
		activation_observer="$(nixbot_activation_observer_command "${activation_unit}")"
		wait_for_in_flight_nixbot_activation "${node}" "${activation_unit}.service" deploy || return "$?"
		printf -v activate_cmd \
			'env NIXOS_INSTALL_BOOTLOADER=%q systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER -E NIXOS_NO_CHECK --expand-environment=no --collect --no-block --no-ask-password --quiet --service-type=exec %s--unit=%q %s && %s' \
			0 \
			"${systemd_run_properties}" \
			"${activation_unit}" \
			"${activation_runner}" \
			"${activation_observer}"
		activation_start_epoch="$(date +%s)"
		if run_activation_with_progress activation_output "${node}" deploy "${activation_unit}" "${activation_start_epoch}" "${activate_cmd}"; then
			return 0
		else
			activation_rc="$?"
		fi
		if is_signal_exit_status "${activation_rc}"; then
			return "${activation_rc}"
		fi
		if command_output_is_pre_switch_rejection "${activation_output}"; then
			mark_deploy_pre_switch_rejected "${node}"
			echo "==> Deploy activation for ${node} was rejected before switching; current generation unchanged" >&2
			return "${activation_rc}"
		fi

		report_activation_lock_contention_if_present "${node}" "${activation_unit}" "${activation_start_epoch}" "${activation_output}" || true
		if command_output_is_pre_admission_ssh_failure "${activation_output}"; then
			if [ "${attempt}" -lt "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
				attempt=$((attempt + 1))
				retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
				echo "==> Deploy SSH connection for ${node} failed before activation admission; retrying (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
				sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
				continue
			fi
			return "${activation_rc}"
		fi
		if command_output_is_transport_loss "${activation_output}" || transport_status_is_retryable "${activation_rc}"; then
			echo "==> Deploy transport closed or failed for ${node}; verifying target state" >&2
			if verify_deploy_target_state_after_transport_loss "${node}" "${system_path}" "${activation_unit}" "${activation_start_epoch}"; then
				echo "==> Deploy for ${node} completed despite transport disconnect" >&2
				return 0
			fi
		fi
		return "${activation_rc}"
	done
}

target_trusted_public_keys_for_copy() {
	local node="$1" configuration="" settings_json=""

	configuration="$(host_nix_config_for "${node}")"
	run_supervised_stdout_capture \
		settings_json \
		"" \
		nix eval --json --no-write-lock-file \
		".#nixosConfigurations.${configuration}.config.nix.settings" || return "$?"
	jq -r '
		[
			(."trusted-public-keys" // []),
			(."extra-trusted-public-keys" // [])
		]
		| add
		| unique
		| join(" ")
	' <<<"${settings_json}"
}

append_extra_trusted_public_keys_option() {
	local trusted_public_keys="$1"
	# shellcheck disable=SC2178
	local -n aetpko_args_out_ref="$2"

	if [ -n "${trusted_public_keys}" ]; then
		# shellcheck disable=SC2034
		aetpko_args_out_ref+=(--option extra-trusted-public-keys "${trusted_public_keys}")
	fi
}

copy_system_path_from_build_cache_to_prepared_target() {
	local node="$1" system_path="$2" retry_policy="$3" cache_url="$4" trusted_public_keys="$5"
	local copy_script=""
	local -a copy_cmd=()

	copy_cmd=(nix)
	append_extra_trusted_public_keys_option "${trusted_public_keys}" copy_cmd
	copy_cmd+=(copy --from "${cache_url}" "${system_path}")
	copy_script="$(shell_quote_argv "${copy_cmd[@]}")"
	echo "Copying built closure to ${node} from ${BUILD_HOST} cache: ${system_path}" >&2
	if [ "${retry_policy}" = "retry" ]; then
		run_prepared_cache_copy_with_retry "${node}" "${system_path}" "${copy_script}"
	else
		ensure_remote_build_output_available "${node}" "${system_path}" &&
			run_prepared_root_command_with_retry \
				"Build-cache copy to ${node}" \
				"${copy_script}"
	fi
}

copy_system_path_from_build_cache_via_local_to_prepared_target() {
	# shellcheck disable=SC2034
	local node="$1" system_path="$2" cache_url="$3" trusted_public_keys="$4"
	# shellcheck disable=SC2034
	local target_store_uri="" copy_nix_sshopts="" remote_copy_output="" copy_rc=0
	local -a copy_cmd=()

	if [ "${PREP_DEPLOY_LOCAL_EXEC}" -eq 1 ]; then
		copy_system_path_from_build_cache_to_prepared_target \
			"${node}" \
			"${system_path}" \
			retry \
			"${cache_url}" \
			"${trusted_public_keys}"
		return
	fi
	require_local_copy_primary_deploy_context "${node}" || return "$?"

	target_store_uri="$(format_ssh_store_uri "${PREP_DEPLOY_SSH_TARGET}")"
	copy_nix_sshopts="${PREP_DEPLOY_NIX_SSHOPTS}"
	if [ -n "${copy_nix_sshopts}" ]; then
		copy_nix_sshopts="-S none -o ControlMaster=no ${copy_nix_sshopts}"
	fi
	copy_cmd=(nix)
	append_extra_trusted_public_keys_option "${trusted_public_keys}" copy_cmd
	copy_cmd+=(copy --from "${cache_url}" --to "${target_store_uri}" "${system_path}")

	echo "Relaying built closure to ${node} from ${BUILD_HOST} cache via local client: ${system_path}" >&2
	run_remote_store_command_with_retry \
		remote_copy_output \
		"Build-cache relay to ${node}" \
		"${copy_nix_sshopts}" \
		"${node}" \
		"${system_path}" \
		-- \
		"${copy_cmd[@]}" || {
		copy_rc="$?"
		if [ "${REMOTE_STORE_FAILURE_TRANSPORT_LOSS}" -eq 1 ]; then
			host_routing_failure_hint "${node}"
		fi
		return "${copy_rc}"
	}
}

validate_build_host_closure_on_prepared_target() {
	local node="$1" system_path="$2" validate_script=""
	local -a validate_cmd=(
		nix
		--offline
		--quiet
		store
		verify
		--no-contents
		--no-trust
		--recursive
		"${system_path}"
	)

	validate_script="$(shell_quote_argv "${validate_cmd[@]}")"
	echo "Validating built closure already present on ${node} build-host store: ${system_path}" >&2
	run_prepared_root_command_with_retry \
		"Build-host closure validation on ${node}" \
		"${validate_script}"
}

prepare_remote_build_system_path_on_prepared_target() {
	local node="$1" system_path="$2" cache_rc=0 cache_url="" trusted_public_keys=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		echo "DRY-RUN: skipping remote-build closure distribution to ${node}: ${system_path}" >&2
		return 0
	fi

	if build_host_shares_store_with_node "${node}"; then
		ensure_remote_build_output_available "${node}" "${system_path}" &&
			validate_build_host_closure_on_prepared_target "${node}" "${system_path}"
		return
	fi

	cache_url="$(build_host_cache_url_for "${BUILD_HOST}")"
	trusted_public_keys="$(target_trusted_public_keys_for_copy "${node}")" || return "$?"

	if remote_build_deploy_uses_local_relay; then
		copy_system_path_from_build_cache_via_local_to_prepared_target \
			"${node}" \
			"${system_path}" \
			"${cache_url}" \
			"${trusted_public_keys}"
	elif [ "${BUILD_HOST_DEPLOY_MODE}" != "auto" ]; then
		copy_system_path_from_build_cache_to_prepared_target \
			"${node}" \
			"${system_path}" \
			retry \
			"${cache_url}" \
			"${trusted_public_keys}"
	elif copy_system_path_from_build_cache_to_prepared_target \
		"${node}" \
		"${system_path}" \
		once \
		"${cache_url}" \
		"${trusted_public_keys}"; then
		return 0
	else
		cache_rc="$?"
		if is_signal_exit_status "${cache_rc}"; then
			return "${cache_rc}"
		fi
		if [ "${PREP_DEPLOY_LOCAL_EXEC}" -eq 1 ]; then
			return "${cache_rc}"
		fi
		echo "warning: Target-side build-cache copy to ${node} did not complete in auto mode; relaying through local client" >&2
		copy_system_path_from_build_cache_via_local_to_prepared_target \
			"${node}" \
			"${system_path}" \
			"${cache_url}" \
			"${trusted_public_keys}"
	fi
}

copy_system_path_from_local_to_prepared_target() {
	local node="$1" system_path="$2" target_store_uri="" copy_nix_sshopts="" copy_output="" copy_rc=0
	local -a copy_cmd=()

	if [ "${PREP_DEPLOY_LOCAL_EXEC}" -eq 1 ]; then
		return 0
	fi

	target_store_uri="$(format_ssh_store_uri "${PREP_DEPLOY_SSH_TARGET}")"
	copy_nix_sshopts="${PREP_DEPLOY_NIX_SSHOPTS}"
	if [ -n "${copy_nix_sshopts}" ]; then
		copy_nix_sshopts="-S none -o ControlMaster=no ${copy_nix_sshopts}"
	fi
	copy_cmd=(nix copy --no-check-sigs --to "${target_store_uri}" "${system_path}")

	echo "Copying built closure to ${node}: ${system_path}" >&2
	if [ "${DRY_RUN}" -eq 1 ]; then
		if [ -n "${copy_nix_sshopts}" ]; then
			printf 'env NIX_SSHOPTS=%q ' "${copy_nix_sshopts}"
		fi
		printf '%q ' "${copy_cmd[@]}"
		echo
		return 0
	fi

	run_remote_store_command_with_retry \
		copy_output \
		"Local build copy to ${node}" \
		"${copy_nix_sshopts}" \
		"" \
		"" \
		-- \
		"${copy_cmd[@]}" || {
		copy_rc="$?"
		if [ "${REMOTE_STORE_FAILURE_TRANSPORT_LOSS}" -eq 1 ]; then
			host_routing_failure_hint "${node}"
		fi
		return "${copy_rc}"
	}
	: "${copy_output}"
}

acquire_remote_build_host_path() {
	local node="$1" built_out_path="$2" candidate_file="$3"
	local age_identity_key="" lease_acquired=0 acquire_rc=0

	run_parented_host_operation_with_retry \
		"${node}" \
		"deploy transport preparation" \
		prepare_host_transport_for_deploy \
		"${node}" \
		1 || return 1

	age_identity_key="${PREP_DEPLOY_AGE_IDENTITY_KEY}"

	if [ -n "${age_identity_key}" ]; then
		ensure_prepared_host_age_identity_material "${node}" "${age_identity_key}" || return 1
	fi

	prepare_remote_build_system_path_on_prepared_target "${node}" "${built_out_path}" || return "$?"
	printf '%s\n' "${built_out_path}" >"${candidate_file}" || return "$?"
	if set_candidate_lease acquire "${node}" "${built_out_path}"; then
		lease_acquired=1
	else
		return "$?"
	fi
	if run_candidate_generation_admission "${built_out_path}" &&
		run_pre_activation_podman_image_pulls "${node}" "${built_out_path}" &&
		run_pre_activation_ai_model_prefetch "${node}" "${built_out_path}"; then
		acquire_rc=0
	else
		acquire_rc="$?"
	fi
	if [ "${acquire_rc}" -ne 0 ] && [ "${lease_acquired}" -eq 1 ]; then
		if set_candidate_lease release "${node}" "${built_out_path}"; then
			rm -f "${candidate_file}"
		fi
	fi
	return "${acquire_rc}"
}

acquire_host() {
	local node="$1" built_out_path="$2" skip_marker="${3:-}" candidate_file="${4:-}"
	local remote_current_path="" age_identity_key=""
	local acquire_rc=0 lease_acquired=0

	log_host_stage "acquire" "${node}" "${GOAL}"
	if [ -n "$(host_parent_for "${node}")" ]; then
		clear_primary_ready "${node}"
	fi

	if [ "${NIXBOT_IF_CHANGED}" -eq 1 ]; then
		if prepare_deploy_context "${node}" primary-only; then
			remote_current_path="$(read_prepared_current_system_path 2>/dev/null || true)"
		fi
		if [ -n "${remote_current_path}" ] && [ "${remote_current_path}" = "${built_out_path}" ]; then
			echo "[${node}] deploy | skip" >&2
			echo "${built_out_path}" >&2
			if [ -n "${skip_marker}" ]; then
				: >"${skip_marker}"
			fi
			return 0
		fi
		if [ -z "${remote_current_path}" ]; then
			echo "==> Current system read for ${node} unavailable; continuing to deploy transport preparation" >&2
		fi
	fi

	if [ "${BUILD_HOST}" != "local" ]; then
		acquire_remote_build_host_path "${node}" "${built_out_path}" "${candidate_file}"
		return "$?"
	fi

	run_parented_host_operation_with_retry \
		"${node}" \
		"deploy transport preparation" \
		prepare_host_transport_for_deploy \
		"${node}" \
		1 || return 1

	age_identity_key="${PREP_DEPLOY_AGE_IDENTITY_KEY}"

	# Missing local age-identity material is a hard precondition failure, not a
	# parent-settle race.
	if [ -n "${age_identity_key}" ]; then
		ensure_prepared_host_age_identity_material "${node}" "${age_identity_key}" || return 1
	fi

	copy_system_path_from_local_to_prepared_target "${node}" "${built_out_path}" || return "$?"
	printf '%s\n' "${built_out_path}" >"${candidate_file}" || return "$?"
	if set_candidate_lease acquire "${node}" "${built_out_path}"; then
		lease_acquired=1
	else
		return "$?"
	fi
	if run_candidate_generation_admission "${built_out_path}" &&
		run_pre_activation_podman_image_pulls "${node}" "${built_out_path}" &&
		run_pre_activation_ai_model_prefetch "${node}" "${built_out_path}"; then
		acquire_rc=0
	else
		acquire_rc="$?"
	fi
	if [ "${acquire_rc}" -ne 0 ] && [ "${lease_acquired}" -eq 1 ]; then
		if set_candidate_lease release "${node}" "${built_out_path}"; then
			rm -f "${candidate_file}"
		fi
	fi
	return "${acquire_rc}"
}

activate_acquired_host() {
	local node="$1" built_out_path="$2" deploy_rc=0 age_identity_key=""

	log_host_stage "deploy" "${node}" "${GOAL}"
	if [ -n "$(host_parent_for "${node}")" ]; then
		clear_primary_ready "${node}"
	fi
	run_parented_host_operation_with_retry \
		"${node}" \
		"deploy transport preparation" \
		prepare_host_transport_for_deploy \
		"${node}" \
		1 || return 1
	age_identity_key="${PREP_DEPLOY_AGE_IDENTITY_KEY}"
	if [ -n "${age_identity_key}" ]; then
		ensure_prepared_host_age_identity_material "${node}" "${age_identity_key}" || return 1
	fi
	# Verify or re-establish the exact acquisition lease before any activation preparation.
	set_candidate_lease acquire "${node}" "${built_out_path}" || return "$?"
	if [ "${DRY_RUN}" -eq 1 ]; then
		run_pre_switch_preparation && activate_prepared_system_path "${node}" "${built_out_path}"
		return "$?"
	fi

	register_active_deploy "${node}"
	if run_pre_switch_preparation &&
		mark_deploy_activation_started "${node}" &&
		activate_prepared_system_path "${node}" "${built_out_path}"; then
		deploy_rc=0
	else
		deploy_rc="$?"
	fi
	set_candidate_lease release "${node}" "${built_out_path}" ||
		echo "warning: candidate lease cleanup deferred for ${node}" >&2
	unregister_active_deploy "${node}"
	return "${deploy_rc}"
}

run_bootstrap_key_checks() {
	local selected_json="$1"
	local -n rbkc_bootstrap_ok_hosts_out_ref="$2" rbkc_bootstrap_failed_hosts_out_ref="$3"
	local node="" target_info="" bootstrap_key="" bootstrap_key_file="" fpr="" rc=0
	local -a selected_hosts=()

	rbkc_bootstrap_ok_hosts_out_ref=()
	rbkc_bootstrap_failed_hosts_out_ref=()

	json_array_to_bash_array "${selected_json}" selected_hosts

	log_section "Phase: Bootstrap Key Check"
	ensure_tmp_dir
	keep_diag_on_failure
	for node in "${selected_hosts[@]}"; do
		[ -n "${node}" ] || continue

		target_info="$(resolve_deploy_target "${node}")"
		bootstrap_key="$(jq -r '.bootstrapKey // empty' <<<"${target_info}")"

		if [ -z "${bootstrap_key}" ]; then
			echo "==> ${node}: no bootstrapKey configured"
			rbkc_bootstrap_ok_hosts_out_ref+=("${node}")
			continue
		fi

		if ! bootstrap_key_file="$(resolve_runtime_key_file "${bootstrap_key}")"; then
			rc=1
			rbkc_bootstrap_failed_hosts_out_ref+=("${node}")
			continue
		fi
		if [ ! -f "${bootstrap_key_file}" ]; then
			echo "==> ${node}: bootstrap key missing: ${bootstrap_key} (resolved: ${bootstrap_key_file})" >&2
			rc=1
			rbkc_bootstrap_failed_hosts_out_ref+=("${node}")
			continue
		fi

		fpr="$(ssh-keygen -lf "${bootstrap_key_file}" 2>/dev/null | tr -s ' ' | cut -d ' ' -f2 || true)"
		if [ -z "${fpr}" ]; then
			echo "==> ${node}: bootstrap key unreadable: ${bootstrap_key} (resolved: ${bootstrap_key_file})" >&2
			rc=1
			rbkc_bootstrap_failed_hosts_out_ref+=("${node}")
			continue
		fi

		echo "==> ${node}: bootstrap key OK (${fpr})"
		rbkc_bootstrap_ok_hosts_out_ref+=("${node}")
	done

	return "${rc}"
}

clean_nixbot_root() {
	local root="$1" mode="$2" path=""

	if [ "${mode}" = "all" ]; then
		if [ -e "${root}" ] || [ -L "${root}" ]; then
			if [ "${DRY_RUN}" -eq 1 ]; then
				printf 'would remove %s\n' "${root}"
			else
				printf 'remove %s\n' "${root}"
				rm -rf -- "${root}"
			fi
		else
			printf 'absent %s\n' "${root}"
		fi
		return 0
	fi

	if [ ! -d "${root}" ]; then
		printf 'absent %s\n' "${root}"
		return 0
	fi

	while IFS= read -r path; do
		[ -n "${path}" ] || continue
		if [ "${DRY_RUN}" -eq 1 ]; then
			printf 'would remove %s\n' "${path}"
		else
			printf 'remove %s\n' "${path}"
			rm -rf -- "${path}"
		fi
	done < <(
		find "${root}" -maxdepth 1 -mindepth 1 -type d \
			\( -name 'run-*' -o -name 'diag-*' \) \
			-mmin +1440 -print 2>/dev/null
	)
	rmdir "${root}" 2>/dev/null || true
}

run_clean_action() {
	local mode="${NIXBOT_CLEAN_MODE:-auto}" rc=0

	log_section "nixbot"
	echo "Version: ${NIXBOT_VERSION}" >&2
	echo "Action: clean" >&2
	echo "Started: ${NIXBOT_RUN_STARTED_AT}" >&2

	log_section "Phase: Clean"
	echo "Mode: ${mode}" >&2
	clean_nixbot_root "${RUNTIME_WORK_ROOT}" "${mode}" || rc=1
	clean_nixbot_root "${NIXBOT_DIAG_KEEP_ROOT}" "${mode}" || rc=1

	log_section "Phase: Summary"
	echo "Action: clean" >&2
	echo "Started: ${NIXBOT_RUN_STARTED_AT}" >&2
	echo "Mode: ${mode}" >&2
	if [ "${DRY_RUN}" -eq 1 ]; then
		echo "Dry run: true" >&2
	fi
	if [ "${rc}" -eq 0 ]; then
		echo "Result: success" >&2
	else
		echo "Result: failure" >&2
	fi
	return "${rc}"
}

##### Host Phase Artifacts #####

init_run_dirs() {
	local diag_dir="$1" run_dir="$2" phase=""
	local -n ird_build_log_dir_out_ref="$3" ird_build_status_dir_out_ref="$4"
	local -n ird_snapshot_log_dir_out_ref="$5" ird_snapshot_status_dir_out_ref="$6"
	local -n ird_deploy_log_dir_out_ref="$7" ird_deploy_status_dir_out_ref="$8"
	local -n ird_build_out_dir_out_ref="$9" ird_snapshot_dir_out_ref="${10}"
	local -n ird_rollback_log_dir_out_ref="${11}" ird_rollback_status_dir_out_ref="${12}"
	local -n ird_health_log_dir_out_ref="${13}" ird_health_status_dir_out_ref="${14}"
	local -n ird_acquire_log_dir_out_ref="${15}" ird_acquire_status_dir_out_ref="${16}"
	local -n ird_candidate_dir_out_ref="${17}"

	# shellcheck disable=SC2034
	{
		ird_build_log_dir_out_ref="$(phase_log_dir_path "${diag_dir}" "build")"
		ird_build_status_dir_out_ref="$(phase_status_dir_path "${diag_dir}" "build")"
		ird_snapshot_log_dir_out_ref="$(phase_log_dir_path "${diag_dir}" "snapshot")"
		ird_snapshot_status_dir_out_ref="$(phase_status_dir_path "${diag_dir}" "snapshot")"
		ird_deploy_log_dir_out_ref="$(phase_log_dir_path "${diag_dir}" "deploy")"
		ird_deploy_status_dir_out_ref="$(phase_status_dir_path "${diag_dir}" "deploy")"
		ird_build_out_dir_out_ref="${run_dir}/build-outs"
		ird_snapshot_dir_out_ref="${run_dir}/snapshots"
		ird_rollback_log_dir_out_ref="$(phase_log_dir_path "${diag_dir}" "rollback")"
		ird_rollback_status_dir_out_ref="$(phase_status_dir_path "${diag_dir}" "rollback")"
		ird_health_log_dir_out_ref="$(phase_log_dir_path "${diag_dir}" "health")"
		ird_health_status_dir_out_ref="$(phase_status_dir_path "${diag_dir}" "health")"
		ird_acquire_log_dir_out_ref="$(phase_log_dir_path "${diag_dir}" "acquire")"
		ird_acquire_status_dir_out_ref="$(phase_status_dir_path "${diag_dir}" "acquire")"
		ird_candidate_dir_out_ref="${run_dir}/acquired-candidates"
	}

	ensure_phase_artifact_dirs "${diag_dir}" build snapshot acquire deploy rollback health
	for phase in build snapshot acquire deploy rollback health; do
		mkdir -p "$(phase_artifact_dir_path "${run_dir}" "${phase}")"
	done
	mkdir -p "${ird_build_out_dir_out_ref}" "${ird_snapshot_dir_out_ref}" "${ird_candidate_dir_out_ref}"
}

phase_dir_path() {
	local base_dir="$1" kind="$2" phase="$3"

	printf '%s/%s.%s\n' "${base_dir}" "${kind}" "${phase}"
}

phase_log_dir_path() {
	phase_dir_path "$1" "logs" "$2"
}

phase_status_dir_path() {
	phase_dir_path "$1" "status" "$2"
}

phase_item_name() {
	local phase="$1" item="$2" subitem="${3:-}"

	case "${phase}" in
	tf)
		[ -n "${subitem}" ] || die "Missing Terraform subitem for phase item name: ${item}"
		printf '%s.%s\n' "${item}" "${subitem}"
		;;
	*)
		printf '%s\n' "${item}"
		;;
	esac
}

phase_item_log_file() {
	local base_dir="$1" phase="$2" item="$3" subitem="${4:-}"

	printf '%s/%s.log\n' "$(phase_log_dir_path "${base_dir}" "${phase}")" "$(phase_item_name "${phase}" "${item}" "${subitem}")"
}

phase_item_status_file() {
	local base_dir="$1" phase="$2" item="$3" subitem="${4:-}"

	printf '%s/%s.rc\n' "$(phase_status_dir_path "${base_dir}" "${phase}")" "$(phase_item_name "${phase}" "${item}" "${subitem}")"
}

phase_dir_item_log_file() {
	local log_dir="$1" item="$2"

	printf '%s/%s.log\n' "${log_dir}" "${item}"
}

phase_dir_item_status_file() {
	local status_dir="$1" item="$2"

	printf '%s/%s.rc\n' "${status_dir}" "${item}"
}

phase_dir_item_duration_file() {
	local status_dir="$1" item="$2"

	printf '%s/%s.duration\n' "${status_dir}" "${item}"
}

_remote_post_switch_user_health_check_once() {
	local ignored_failed_system_units="${1:-}" node="${2:-}"
	local units="" unit="" user="" uid="" home="" runtime_dir="" bus=""
	local held_user_units="" held_units="" held_unit="" held_state=""
	local deferred_resources=""
	local expected_units="" expected_unit="" expected_state=""
	local load_state="" active_state="" sub_state="" need_daemon_reload=""
	local raw_user_jobs="" pending_start_job=""
	local failed_output="" system_failed_output=""
	local transitional_output="" system_transitional_output="" required_units=""
	local podman_unhealthy_output="" podman_starting_output=""
	local podman_mutation_output=""
	local expected_runtime_output="" expected_runtime_status=0
	local runtime_starting_output="" runtime_failure_output=""
	local system_podman_unhealthy_output="" system_podman_starting_output=""
	local had_host_failures=0 had_service_failures=0 had_starting=0
	local starting_output="" unhealthy_output="" expected_failure_output=""
	local held_output="" held_failure_output=""
	NIXBOT_HEALTH_SETTLING_TIMEOUT_SECONDS=0
	NIXBOT_HEALTH_SETTLING_TIMEOUT_UNIT_COUNT=0

	if ! held_user_units="$(_remote_health_check_held_user_units)"; then
		echo "[health-check] FAILED — durable hold state is unavailable" >&2
		return 1
	fi
	if ! deferred_resources="$(_remote_health_check_deferred_resources "${node}")"; then
		echo "[health-check] FAILED — deferred resource isolation is unavailable" >&2
		return 3
	fi

	system_failed_output="$(
		{ systemctl list-units --failed --no-legend --plain 2>/dev/null || true; } |
			_remote_health_check_unit_rows failed system '' "${ignored_failed_system_units}"
	)"
	if [ -n "${system_failed_output}" ]; then
		had_service_failures=1
		echo "[health-check] FAILED system units:" >&2
		echo "${system_failed_output}" >&2
	fi
	system_transitional_output="$(
		{ systemctl list-units --state=activating,deactivating,reloading --type=service --no-legend --plain 2>/dev/null || true; } |
			_remote_health_check_unit_rows settling system
	)"
	if [ -n "${system_transitional_output}" ]; then
		had_starting=1
		starting_output="${starting_output}${starting_output:+
}[system units still settling]
${system_transitional_output}"
	fi
	system_podman_unhealthy_output="$(_remote_health_check_podman_unhealthy_containers)"
	if [ -n "${system_podman_unhealthy_output}" ]; then
		unhealthy_output="${unhealthy_output}${unhealthy_output:+
}[system]
${system_podman_unhealthy_output}"
	fi
	system_podman_starting_output="$(_remote_health_check_podman_starting_containers)"
	if [ -n "${system_podman_starting_output}" ]; then
		had_starting=1
		starting_output="${starting_output}${starting_output:+
}[system]
${system_podman_starting_output}"
	fi

	units="$(
		{
			_remote_managed_user_names
			cut -f1 <<<"${held_user_units}"
		} | sed '/^$/d' | sort -u
	)"
	while IFS= read -r user; do
		[ -n "${user}" ] || continue
		held_units="$(awk -F '\t' -v user="${user}" '$1 == user { print $2 }' <<<"${held_user_units}")"
		uid="$(id -u "${user}" 2>/dev/null || true)"
		if [ -z "${uid}" ]; then
			if [ -n "${held_units}" ]; then
				had_host_failures=1
				held_failure_output="${held_failure_output}${held_failure_output:+
}user=${user} hold=active account=missing"
			fi
			continue
		fi
		home="$(getent passwd "${user}" | cut -d: -f6 || true)"
		[ -n "${home}" ] || home="/"
		if ! expected_units="$(_remote_health_check_expected_user_units "${user}" "${held_units}")"; then
			had_host_failures=1
			expected_failure_output="${expected_failure_output}${expected_failure_output:+
}user=${user} declaration-query=failed"
			continue
		fi
		if ! systemctl is-active --quiet "user@${uid}.service" 2>/dev/null; then
			if [ -n "${expected_units}" ] || [ -n "${held_units}" ]; then
				had_host_failures=1
				expected_failure_output="${expected_failure_output}${expected_failure_output:+
}user=${user} user-manager=inactive expected-units=$(wc -w <<<"${expected_units}") held-units=$(wc -w <<<"${held_units}")"
			fi
			continue
		fi
		runtime_dir="/run/user/${uid}"
		bus="unix:path=${runtime_dir}/bus"
		raw_user_jobs="$(
			setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
				env XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
				systemctl --user list-jobs --no-legend --plain 2>/dev/null || true
		)"
		# Quadlet runtime verification starts the declared ready target. Run it
		# before sampling unit state so a successful retry cannot leave this
		# health pass reporting the failed probe state that it just repaired.
		expected_runtime_status=0
		expected_runtime_output="$(_remote_health_check_expected_runtime \
			"${user}" "${held_units}")" || expected_runtime_status="$?"
		if [ "${expected_runtime_status}" -ne 0 ]; then
			unhealthy_output="${unhealthy_output}${unhealthy_output:+
}[user ${user} expected compose runtime]
query-failed user=${user}"
		elif [ -n "${expected_runtime_output}" ]; then
			runtime_starting_output="$(grep '^starting ' <<<"${expected_runtime_output}" || true)"
			runtime_failure_output="$(grep -v '^starting ' <<<"${expected_runtime_output}" || true)"
			if [ -n "${runtime_starting_output}" ]; then
				had_starting=1
				starting_output="${starting_output}${starting_output:+
}[user ${user} expected compose runtime still settling]
${runtime_starting_output}"
			fi
			if [ -n "${runtime_failure_output}" ]; then
				unhealthy_output="${unhealthy_output}${unhealthy_output:+
}[user ${user} expected compose runtime]
${runtime_failure_output}"
			fi
		fi
		while IFS= read -r held_unit; do
			[ -n "${held_unit}" ] || continue
			held_state="$(_remote_health_check_user_unit_state \
				"${user}" "${runtime_dir}" "${bus}" "${held_unit}")"
			load_state="$(awk -F= '$1 == "LoadState" { print $2; exit }' <<<"${held_state}")"
			active_state="$(awk -F= '$1 == "ActiveState" { print $2; exit }' <<<"${held_state}")"
			sub_state="$(awk -F= '$1 == "SubState" { print $2; exit }' <<<"${held_state}")"
			need_daemon_reload="$(awk -F= '$1 == "NeedDaemonReload" { print $2; exit }' <<<"${held_state}")"
			if [ "${load_state}" != "loaded" ] || [ "${need_daemon_reload}" = "yes" ]; then
				had_host_failures=1
				held_failure_output="${held_failure_output}${held_failure_output:+
}user=${user} unit=${held_unit} hold=active load=${load_state:-unknown} state=${active_state:-unknown}/${sub_state:-unknown} need-daemon-reload=${need_daemon_reload:-unknown}"
				continue
			fi
			case "${active_state}" in
			inactive)
				held_output="${held_output}${held_output:+
}user=${user} unit=${held_unit} hold=active state=${active_state}/${sub_state:-unknown}"
				;;
			deactivating)
				had_starting=1
				starting_output="${starting_output}${starting_output:+
}[user ${user} held units still stopping]
${held_unit} loaded ${active_state} ${sub_state:-unknown}"
				;;
			*)
				had_service_failures=1
				held_failure_output="${held_failure_output}${held_failure_output:+
}user=${user} unit=${held_unit} hold=active state=${active_state:-unknown}/${sub_state:-unknown}"
				;;
			esac
		done <<<"${held_units}"
		while IFS= read -r expected_unit; do
			[ -n "${expected_unit}" ] || continue
			expected_state="$(_remote_health_check_user_unit_state \
				"${user}" "${runtime_dir}" "${bus}" "${expected_unit}")"
			load_state="$(awk -F= '$1 == "LoadState" { print $2; exit }' <<<"${expected_state}")"
			active_state="$(awk -F= '$1 == "ActiveState" { print $2; exit }' <<<"${expected_state}")"
			sub_state="$(awk -F= '$1 == "SubState" { print $2; exit }' <<<"${expected_state}")"
			need_daemon_reload="$(awk -F= '$1 == "NeedDaemonReload" { print $2; exit }' <<<"${expected_state}")"
			if [ "${load_state}" != "loaded" ] || [ "${need_daemon_reload}" = "yes" ]; then
				had_host_failures=1
				expected_failure_output="${expected_failure_output}${expected_failure_output:+
}user=${user} unit=${expected_unit} load=${load_state:-unknown} state=${active_state:-unknown}/${sub_state:-unknown} need-daemon-reload=${need_daemon_reload:-unknown}"
				continue
			fi
			pending_start_job=""
			case "${active_state}" in
			active) ;;
			activating | deactivating | reloading)
				had_starting=1
				starting_output="${starting_output}${starting_output:+
}[user ${user} expected units still settling]
${expected_unit} loaded ${active_state} ${sub_state:-unknown}"
				;;
			inactive)
				if pending_start_job="$(_remote_health_check_pending_start_job_for_unit \
					"${expected_unit}" <<<"${raw_user_jobs}")"; then
					had_starting=1
					starting_output="${starting_output}${starting_output:+
}[user ${user} expected units queued for start]
${expected_unit} loaded ${active_state} ${sub_state:-unknown} ${pending_start_job}"
				else
					had_service_failures=1
					expected_failure_output="${expected_failure_output}${expected_failure_output:+
}user=${user} unit=${expected_unit} load=${load_state} state=${active_state:-unknown}/${sub_state:-unknown} need-daemon-reload=${need_daemon_reload:-unknown} job=none"
				fi
				;;
			*)
				had_service_failures=1
				expected_failure_output="${expected_failure_output}${expected_failure_output:+
}user=${user} unit=${expected_unit} load=${load_state} state=${active_state:-unknown}/${sub_state:-unknown} need-daemon-reload=${need_daemon_reload:-unknown}"
				;;
			esac
		done <<EOF_EXPECTED_UNITS
${expected_units}
EOF_EXPECTED_UNITS
		required_units="${expected_units}"$'\n'"${held_units}"
		failed_output="$(
			{ setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
				env XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
				systemctl --user list-units --failed --no-legend --plain 2>/dev/null || true; } |
				_remote_health_check_unit_rows failed "user/${user}" "${required_units}"
		)"
		if [ -n "${failed_output}" ]; then
			had_service_failures=1
			echo "[health-check] FAILED units for user ${user}:" >&2
			echo "${failed_output}" >&2
		fi
		transitional_output="$(
			{ setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
				env XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
				systemctl --user list-units --state=activating,deactivating,reloading --type=service,target --no-legend --plain 2>/dev/null || true; } |
				_remote_health_check_unit_rows settling "user/${user}" "${required_units}"
		)"
		if [ -n "${transitional_output}" ]; then
			had_starting=1
			starting_output="${starting_output}${starting_output:+
}[user ${user} units still settling]
${transitional_output}"
			while read -r unit _; do
				[ -n "${unit}" ] || continue
				_remote_health_check_record_user_unit_timeout \
					"${user}" "${runtime_dir}" "${bus}" "${unit}"
			done < <(awk '!seen[$1]++ { print $1 }' <<<"${transitional_output}")
		fi
		podman_mutation_output="$(_remote_health_check_rootless_mutations "${runtime_dir}")"
		if [ -n "${podman_mutation_output}" ]; then
			had_starting=1
			starting_output="${starting_output}${starting_output:+
}[user ${user} rootless podman mutations]
${podman_mutation_output}"
		fi
		podman_unhealthy_output="$(
			cd /
			setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
				env HOME="${home}" XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
				sh -c 'cd /; podman ps --filter health=unhealthy --format "unhealthy {{.Names}} {{.Status}}" 2>/dev/null || true'
		)"
		if [ -n "${podman_unhealthy_output}" ]; then
			unhealthy_output="${unhealthy_output}${unhealthy_output:+
}[user ${user}]
${podman_unhealthy_output}"
		fi
		podman_starting_output="$(
			cd /
			setpriv --reuid="${user}" --regid="$(id -g "${user}")" --init-groups \
				env HOME="${home}" XDG_RUNTIME_DIR="${runtime_dir}" DBUS_SESSION_BUS_ADDRESS="${bus}" \
				sh -c 'cd /; podman ps --filter health=starting --format "starting {{.Names}} {{.Status}}" 2>/dev/null || true'
		)"
		if [ -n "${podman_starting_output}" ]; then
			had_starting=1
			starting_output="${starting_output}${starting_output:+
}[user ${user}]
${podman_starting_output}"
		fi
	done <<EOF_HC_UNITS
${units}
EOF_HC_UNITS
	if [ -n "${held_output}" ]; then
		echo "[health-check] durable held user units are stopped:" >&2
		echo "${held_output}" >&2
	fi
	if [ -n "${deferred_resources}" ]; then
		echo "[health-check] host generation deployed with safely deferred held resources:" >&2
		while IFS= read -r evidence; do
			[ -n "${evidence}" ] || continue
			echo "[host-agent-generation-evidence] ${evidence}" >&2
		done <<<"${deferred_resources}"
	fi
	if [ -n "${held_failure_output}" ]; then
		echo "[health-check] FAILED durable held user units:" >&2
		echo "${held_failure_output}" >&2
	fi
	if [ -n "${expected_failure_output}" ]; then
		echo "[health-check] FAILED declared managed user units:" >&2
		echo "${expected_failure_output}" >&2
	fi

	if [ -n "${unhealthy_output}" ] && [ "${had_starting}" -eq 1 ]; then
		starting_output="${starting_output}${starting_output:+
}${unhealthy_output}"
	elif [ -n "${unhealthy_output}" ]; then
		had_service_failures=1
		echo "[health-check] UNHEALTHY Podman containers after deploy:" >&2
		echo "${unhealthy_output}" >&2
	fi

	if [ "${had_host_failures}" -eq 1 ]; then
		echo "[health-check] FAILED — rollback-eligible host failures detected after deploy" >&2
		return 3
	fi
	if [ "${had_service_failures}" -eq 1 ]; then
		echo "[health-check] FAILED — service failures detected after deploy" >&2
		return 1
	fi
	if [ "${had_starting}" -eq 1 ]; then
		echo "[health-check] deployment work still settling:" >&2
		echo "${starting_output}" >&2
		return 2
	fi

	echo "[health-check] ok" >&2
}

_remote_health_check_starting_timeout_seconds() {
	local timeout=""
	local max_timeout="${NIXBOT_HEALTH_SETTLING_TIMEOUT_SECONDS:-0}"
	local unit_count="${NIXBOT_HEALTH_SETTLING_TIMEOUT_UNIT_COUNT:-0}"
	local control_registry="${NIXBOT_PODMAN_COMPOSE_CONTROL_REGISTRY:-/run/current-system/share/podman-compose/control-registry.json}"

	if [ -r "${control_registry}" ]; then
		unit_count="$((unit_count + $(grep -Eo '"timeoutReadySeconds":[[:space:]]*[0-9]+' "${control_registry}" | wc -l)))"
		while IFS= read -r timeout; do
			case "${timeout}" in
			"" | *[!0-9]*) continue ;;
			esac
			if [ "${timeout}" -gt "${max_timeout}" ]; then
				max_timeout="${timeout}"
			fi
		done < <(grep -Eo '"timeoutReadySeconds":[[:space:]]*[0-9]+' "${control_registry}" | sed -E 's/.*:[[:space:]]*//')
	fi

	if [ "${max_timeout}" -gt 0 ]; then
		if [ "${unit_count}" -gt 1 ]; then
			max_timeout="$((max_timeout + (unit_count - 1) * 30))"
		fi
		printf '%s\n' "${max_timeout}"
		return 0
	fi

	return 1
}

_remote_post_switch_user_health_check() {
	local ignored_failed_system_units="${1:-}" node="${2:-}"
	local timeout_seconds="" poll_seconds=5 start_epoch="" now_epoch="" rc=0
	local NIXBOT_HEALTH_BASELINE_TIMER_UNITS=""

	start_epoch="$(date +%s)"
	NIXBOT_HEALTH_BASELINE_TIMER_UNITS="$(_remote_health_check_baseline_timer_units)"
	if [ -n "${NIXBOT_HEALTH_BASELINE_TIMER_UNITS}" ]; then
		echo "[health-check] pre-existing timer work does not block deployment health:" >&2
		echo "${NIXBOT_HEALTH_BASELINE_TIMER_UNITS}" >&2
	fi

	while :; do
		if _remote_post_switch_user_health_check_once "${ignored_failed_system_units}" "${node}"; then
			return 0
		else
			rc="$?"
		fi

		if [ "${rc}" -ne 2 ]; then
			return "${rc}"
		fi

		if [ -z "${timeout_seconds}" ]; then
			if ! timeout_seconds="$(_remote_health_check_starting_timeout_seconds)"; then
				echo "[health-check] FAILED — deployment work is still settling, but no service-owned timeoutReadySeconds metadata was found" >&2
				return 1
			fi
			echo "[health-check] waiting up to ${timeout_seconds}s for deployment work to settle" >&2
		fi

		now_epoch="$(date +%s)"
		if [ $((now_epoch - start_epoch)) -ge "${timeout_seconds}" ]; then
			echo "[health-check] FAILED — deployment work still settling after ${timeout_seconds}s" >&2
			return 1
		fi

		sleep "${poll_seconds}"
	done
}

# Classify one list-units snapshot. Only blocking rows go to stdout.
_remote_health_check_unit_rows() {
	local sample="$1" scope="$2" required=$'\n'"${3:-}"$'\n' host_ignore=$'\n'"${4:-}"$'\n'
	local baseline=$'\n'"${NIXBOT_HEALTH_BASELINE_TIMER_UNITS:-}"$'\n'
	local root=/etc/abird/fleet/rollout-health label="scope=system" valid_scope=0
	local LC_ALL=C atom='([A-Za-z0-9_.:-]|\\x[[:xdigit:]]{2})' service_re=""
	local row="" unit="" state="" key="" mode=""
	local -a host_ignored=() transient=()

	service_re="^${atom}+(@${atom}+)?[.]service$"
	if [[ ${scope} == system ]]; then
		valid_scope=1
	elif [[ ${scope} =~ ^user/[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ && ! ${scope} =~ ^user/[0-9]+$ ]]; then
		label="user=${scope#user/}"
		valid_scope=1
	fi
	while IFS= read -r row; do
		read -r unit _ state _ <<<"${row}"
		[[ -n ${unit} ]] || continue
		# Podman transient executions are reconciled against container health.
		case ${row} in
		*'[systemd-run]'*podman*'healthcheck run '* | *'.podman-wrapped healthcheck run '*)
			[[ ${sample} != failed ]] || transient+=("${row}")
			continue
			;;
		esac
		# A settled row isn't evidence of a transition. Don't resample it.
		if [[ ${sample} == settling && (${state} == active || ${state} == inactive) ]]; then
			continue
		fi
		key=$'\n'"${unit}"$'\n'
		mode=default
		if [[ ${required} == *"${key}"* ]]; then
			mode=blocking
		elif [[ ${valid_scope} == 1 && ${#unit} -le 255 && ${unit} != .* && ${unit} =~ ${service_re} ]]; then
			if [[ -f ${root}/advisory/${scope}/${unit} ]]; then
				mode=advisory
			fi
			if [[ -f ${root}/ignore/${scope}/${unit} ]]; then
				if [[ ${mode} == advisory ]]; then
					printf '[health-check] conflicting rollout markers: %s unit=%s\n' "${label}" "${unit}" >&2
					mode=blocking
				else
					mode=ignore
				fi
			fi
		fi
		# Host-owned policy applies only to failed system units with no marker.
		if [[ ${mode} == default && ${scope} == system && ${sample}:${state} == failed:failed &&
			${host_ignore} == *"${key}"* ]]; then
			mode=inventory
		fi
		case ${mode}:${state} in
		advisory:failed | advisory:activating | advisory:deactivating | advisory:reloading)
			printf '[health-check] warning: advisory %s unit=%s state=%s\n' "${label}" "${unit}" "${state}" >&2
			;;
		ignore:failed)
			printf '[health-check] ignored by rollout policy: %s unit=%s state=failed\n' "${label}" "${unit}" >&2
			;;
		inventory:failed) host_ignored+=("${row}") ;;
		*)
			if [[ ${scope} == system && ${sample} == settling && ${baseline} == *"${key}"* ]]; then
				continue
			fi
			printf '%s\n' "${row}"
			;;
		esac
	done
	if ((${#transient[@]})); then
		if [[ ${scope} == system ]]; then
			echo '[health-check] transient system Podman healthcheck units observed; checking current container health:' >&2
		else
			echo "[health-check] transient Podman healthcheck units observed for user ${scope#user/}; checking current container health:" >&2
		fi
		printf '%s\n' "${transient[@]}" >&2
	fi
	if ((${#host_ignored[@]})); then
		echo '[health-check] failed system units ignored by host policy:' >&2
		printf '%s\n' "${host_ignored[@]}" >&2
	fi
}

_remote_health_check_baseline_timer_units() {
	local raw_output="" line="" unit="" triggered_by=""

	raw_output="$(systemctl list-units --state=activating,deactivating,reloading --type=service --no-legend --plain 2>/dev/null || true)"
	while IFS= read -r line; do
		[ -n "${line}" ] || continue
		unit="${line%% *}"
		triggered_by="$(systemctl show "${unit}" --property=TriggeredBy --value 2>/dev/null || true)"
		if grep -Eq '(^|[[:space:]])[^[:space:]]+\.timer($|[[:space:]])' <<<"${triggered_by}"; then
			printf '%s\n' "${unit}"
		fi
	done <<<"${raw_output}"
}

_remote_health_check_podman_unhealthy_containers() {
	cd /
	podman ps --filter health=unhealthy --format 'unhealthy {{.Names}} {{.Status}}' 2>/dev/null || true
}

_remote_health_check_podman_starting_containers() {
	cd /
	podman ps --filter health=starting --format 'starting {{.Names}} {{.Status}}' 2>/dev/null || true
}

_remote_health_check_rootless_mutations() {
	local runtime_dir="$1" marker="" pid="" service="" reason="" started_at=""
	[ -n "${runtime_dir}" ] || return 0
	for marker in "${runtime_dir}"/podman-compose/rootless-mutations/*; do
		[ -f "${marker}" ] || continue
		pid="$(sed -n 's/^pid=//p' "${marker}" 2>/dev/null | head -n 1)"
		case "${pid}" in
		"" | *[!0-9]*) continue ;;
		esac
		kill -0 "${pid}" 2>/dev/null || continue
		service="$(sed -n 's/^service=//p' "${marker}" 2>/dev/null | head -n 1)"
		reason="$(sed -n 's/^reason=//p' "${marker}" 2>/dev/null | head -n 1)"
		started_at="$(sed -n 's/^startedAt=//p' "${marker}" 2>/dev/null | head -n 1)"
		[ -n "${service}" ] || service="${marker##*/}"
		printf 'rootless-mutation %s pid=%s reason=%s startedAt=%s\n' "${service}" "${pid}" "${reason:-unknown}" "${started_at:-unknown}"
	done
}

build_post_switch_health_check_cmd() {
	local ignored_failed_system_units="${1:-}" node="${2:-}" invoke_cmd=""

	printf -v invoke_cmd '_remote_post_switch_user_health_check %q %q' \
		"${ignored_failed_system_units}" "${node}"
	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_health_check_unit_rows \
		_remote_health_check_baseline_timer_units \
		_remote_health_check_podman_unhealthy_containers \
		_remote_health_check_podman_starting_containers \
		_remote_health_check_rootless_mutations \
		_remote_health_check_starting_timeout_seconds \
		_remote_managed_user_names \
		_remote_health_check_held_user_units \
		_remote_health_check_deferred_resources \
		_remote_health_check_expected_user_units \
		_remote_health_check_expected_runtime \
		_remote_health_check_pending_start_job_for_unit \
		_remote_health_check_user_unit_state \
		_remote_health_check_record_user_unit_timeout \
		_remote_post_switch_user_health_check_once \
		_remote_post_switch_user_health_check
}

run_prepared_post_switch_health_check() {
	local node="$1" health_check_cmd="$2"

	if ! run_post_switch_health_transport_preparation_with_retry "${node}"; then
		printf '%s\n' "[health-check] unavailable: failed to prepare deploy context" >&2
		return 1
	fi

	retry_transport_command \
		"Health check on ${node}" \
		refresh_prepared_primary_target \
		run_prepared_root_command \
		"${health_check_cmd}"
}

run_post_switch_health_check() {
	local node="$1" log_file="${2:-}" health_check_cmd="" ignored_failed_system_units=""

	if [ "${DRY_RUN}" -eq 1 ]; then
		return 0
	fi

	ignored_failed_system_units="$(health_check_ignored_failed_system_units_for "${node}")"
	health_check_cmd="$(build_post_switch_health_check_cmd "${ignored_failed_system_units}" "${node}")"
	run_with_host_log_prefix_context health run_with_combined_output \
		run_prepared_post_switch_health_check "${node}" "${health_check_cmd}" |
		record_advisory_health_warnings "${log_file:+${log_file}.warnings}" |
		if [ -n "${log_file}" ]; then
			tee_prefixed_host_logs "${node}" "${log_file}" health
		else
			format_host_console_logs | prefix_host_logs "${node}" health
		fi >&2
	return "${PIPESTATUS[0]}"
}

run_post_switch_health_check_job() {
	local node="$1" status_file="$2" log_file="$3" rc=0

	(
		set +e
		rm -f "${status_file}"
		run_post_switch_health_check "${node}" "${log_file}"
		rc="$?"
		write_status_file "${status_file}" "${rc}"
		exit "${rc}"
	)
}

run_post_switch_health_check_phase() {
	local snapshot_dir="$1" rollback_log_dir="$2" rollback_status_dir="$3"
	local health_log_dir="$4" health_status_dir="$5" verify_parallel="$6" verify_parallel_jobs="$7"
	# shellcheck disable=SC2178
	local -n hcp_successful_hosts_ref="$8"
	local node="" phase_rc=0 active_jobs=0 status_file="" log_file="" status=""
	local -a health_check_failed_hosts=() health_check_rollback_hosts=() remaining_successful=()

	log_section "Phase: Health Check"
	echo "Scanning.." >&2

	for node in "${hcp_successful_hosts_ref[@]}"; do
		[ -n "${node}" ] || continue
		status_file="$(phase_dir_item_status_file "${health_status_dir}" "${node}")"
		log_file="$(phase_dir_item_log_file "${health_log_dir}" "${node}")"
		if [ "${verify_parallel}" -eq 1 ]; then
			run_post_switch_health_check_job "${node}" "${status_file}" "${log_file}" &
			active_jobs=$((active_jobs + 1))
			wait_for_job_slot active_jobs "${verify_parallel_jobs}" || return "$?"
			continue
		fi
		status=0
		if run_post_switch_health_check "${node}" "${log_file}"; then
			remaining_successful+=("${node}")
		else
			status="$?"
			echo "Health check failed for ${node}" >&2
			health_check_failed_hosts+=("${node}")
			[ "${status}" != "3" ] || health_check_rollback_hosts+=("${node}")
		fi
	done

	if [ "${verify_parallel}" -eq 1 ]; then
		drain_job_slots active_jobs || return "$?"
		for node in "${hcp_successful_hosts_ref[@]}"; do
			[ -n "${node}" ] || continue
			status_file="$(phase_dir_item_status_file "${health_status_dir}" "${node}")"
			if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
				echo "Health check failed for ${node}" >&2
				health_check_failed_hosts+=("${node}")
				continue
			fi
			if [ "${status}" = "0" ]; then
				remaining_successful+=("${node}")
			else
				echo "Health check failed for ${node}" >&2
				health_check_failed_hosts+=("${node}")
				[ "${status}" != "3" ] || health_check_rollback_hosts+=("${node}")
			fi
		done
	fi

	[ "${#health_check_failed_hosts[@]}" -ne 0 ] || return 0

	phase_rc=1

	for node in "${health_check_failed_hosts[@]}"; do
		append_unique_array_item HEALTH_FAILED_HOSTS "${node}"
	done
	if [ "${ROLLBACK_ON_FAILURE}" -eq 1 ] && [ "${#health_check_rollback_hosts[@]}" -gt 0 ]; then
		rollback_failed_health_hosts "${snapshot_dir}" "${rollback_log_dir}" "${rollback_status_dir}" "${health_check_rollback_hosts[@]}"
	fi

	hcp_successful_hosts_ref=("${remaining_successful[@]}")

	return "${phase_rc}"
}

_remote_activation_lock_contention_report() {
	local node="$1" activation_unit="$2" since="$3" force_report="$4"
	local journal_unit="" unit_log="" units="" recent=""

	case "${activation_unit}" in
	*.service)
		journal_unit="${activation_unit}"
		;;
	*)
		journal_unit="${activation_unit}.service"
		;;
	esac

	unit_log="$(journalctl -u "${journal_unit}" --since "${since}" --no-pager -o cat 2>/dev/null || true)"
	if [ "${force_report}" -ne 1 ] &&
		! printf '%s\n' "${unit_log}" | grep -Eq 'Could not acquire lock|/run/nixos/switch-to-configuration.lock'; then
		return 0
	fi

	echo "==> ${node}: switch-to-configuration lock contention detected" >&2
	echo "Current nixbot activation units:" >&2
	units="$(systemctl list-units 'nixbot-switch-to-configuration-*.service' 'nixbot-rollback-to-configuration-*.service' --all --no-legend --plain 2>/dev/null || true)"
	if [ -n "${units}" ]; then
		echo "${units}" >&2
	else
		echo "(none)" >&2
	fi

	echo "Recent switch-to-configuration journal:" >&2
	recent="$(
		journalctl --since "${since}" --no-pager -o short-iso 2>/dev/null |
			grep -E 'nixbot-(switch|rollback)-to-configuration|switch-to-configuration|/run/nixos/switch-to-configuration.lock|Could not acquire lock|Acquiring lock|Creating lock file' |
			tail -n 120 || true
	)"
	if [ -n "${recent}" ]; then
		echo "${recent}" >&2
	elif [ -n "${unit_log}" ]; then
		echo "${unit_log}" | tail -n 80 >&2
	else
		echo "(no recent switch-to-configuration journal entries found)" >&2
	fi
}

build_activation_lock_contention_report_cmd() {
	local node="$1" activation_unit="$2" since_epoch="$3" force_report="$4"
	local invoke_cmd=""

	printf -v invoke_cmd '_remote_activation_lock_contention_report %q %q %q %q' \
		"${node}" \
		"${activation_unit}" \
		"@${since_epoch}" \
		"${force_report}"
	emit_remote_function_command \
		"${invoke_cmd}" \
		_remote_activation_lock_contention_report
}

report_activation_lock_contention_if_present() {
	local node="$1" activation_unit="$2" since_epoch="$3" activation_output="${4:-}"
	local report_cmd="" report_output="" force_report=0

	if [ -z "${since_epoch}" ]; then
		return 0
	fi

	if printf '%s\n' "${activation_output}" | grep -Eq 'Could not acquire lock|/run/nixos/switch-to-configuration.lock'; then
		force_report=1
	fi

	report_cmd="$(build_activation_lock_contention_report_cmd "${node}" "${activation_unit}" "${since_epoch}" "${force_report}")"
	if run_supervised_combined_capture report_output run_prepared_root_command "${report_cmd}" &&
		[ -n "${report_output}" ]; then
		printf '%s\n' "${report_output}" >&2
	fi
}

write_status_file() {
	local status_file="$1" rc="$2"

	printf '%s\n' "${rc}" >"${status_file}"
}

read_status_file() {
	local status_file="$1"

	[ -s "${status_file}" ] || return 1
	cat "${status_file}"
}

write_duration_file() {
	local duration_file="$1" seconds="$2"

	printf '%s\n' "${seconds}" >"${duration_file}"
}

read_duration_file() {
	local duration_file="$1"

	[ -s "${duration_file}" ] || return 1
	cat "${duration_file}"
}

elapsed_seconds() {
	local start_epoch="$1" now_epoch="${2:-}"

	[ -n "${start_epoch}" ] || return 1
	[ -n "${now_epoch}" ] || now_epoch="$(date +%s)"
	printf '%s\n' "$((now_epoch - start_epoch))"
}

format_duration() {
	local seconds="${1:-}" hours=0 minutes=0 remainder=0

	[[ "${seconds}" =~ ^[0-9]+$ ]] || return 1
	if [ "${seconds}" -lt 60 ]; then
		printf '%ss' "${seconds}"
		return
	fi
	if [ "${seconds}" -lt 3600 ]; then
		printf '%sm%02ds' "$((seconds / 60))" "$((seconds % 60))"
		return
	fi
	hours=$((seconds / 3600))
	remainder=$((seconds % 3600))
	minutes=$((remainder / 60))
	printf '%sh%02dm%02ds' "${hours}" "${minutes}" "$((remainder % 60))"
}

format_epoch() {
	local epoch="$1"

	date -d "@${epoch}" '+%Y-%m-%d %H:%M:%S %z'
}

log_host_phase_duration() {
	local node="$1" phase="$2" seconds="$3" log_file="${4:-}" label="" line=""

	case "${phase}" in
	build) label="Build" ;;
	snapshot) label="Snapshot" ;;
	acquire) label="Acquire" ;;
	deploy) label="Deploy" ;;
	*) label="${phase}" ;;
	esac
	line="${label} duration: $(format_duration "${seconds}")"
	if [ -n "${log_file}" ]; then
		printf '%s\n' "${line}" | tee_host_log_filter "${node}" "${log_file}" "${phase}" >&2
	elif [ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ]; then
		printf '%s\n' "${line}" | host_log_filter "${node}" "${phase}" >&2
	else
		printf '%s\n' "${line}" >&2
	fi
}

ensure_phase_artifact_dirs() {
	local base_dir="$1"
	shift
	local phase=""

	for phase in "$@"; do
		[ -n "${phase}" ] || continue
		mkdir -p \
			"$(phase_log_dir_path "${base_dir}" "${phase}")" \
			"$(phase_status_dir_path "${base_dir}" "${phase}")"
	done
}

phase_artifact_dir_path() {
	local base_dir="$1" phase="$2"

	printf '%s/artifacts.%s\n' "${base_dir}" "${phase}"
}

ensure_phase_runtime_dirs() {
	local base_dir="$1"
	shift
	local phase=""

	ensure_phase_artifact_dirs "${base_dir}" "$@"
	for phase in "$@"; do
		[ -n "${phase}" ] || continue
		mkdir -p "$(phase_artifact_dir_path "${base_dir}" "${phase}")"
	done
}

##### Build Phase #####

format_ssh_store_uri() {
	local ssh_target="$1" user_prefix="" host_only=""

	if [[ "${ssh_target}" == *@* ]]; then
		user_prefix="${ssh_target%@*}@"
	fi
	host_only="$(ssh_host_from_target "${ssh_target}")"
	if [[ "${host_only}" == *:* ]]; then
		host_only="[${host_only}]"
	fi
	printf 'ssh-ng://%s%s\n' "${user_prefix}" "${host_only}"
}

prepare_role_host_ssh_context() {
	local role_host="$1"
	# shellcheck disable=SC2178,SC2034
	local -n prhsc_ssh_target_out_ref="$2" prhsc_ssh_opts_out_ref="$3" prhsc_nix_sshopts_out_ref="$4"
	local target_info="" port="" effective_proxy_chain="" bootstrap_nix_sshopts=""
	local -a bootstrap_ssh_opts=()
	local -A target_fields=()

	target_info="$(resolve_deploy_target "${role_host}")" || return 1
	json_object_to_bash_map "${target_info}" target_fields || return 1
	port="${target_fields[port]:-22}"
	if [ -n "${target_fields[proxyJump]:-}" ]; then
		effective_proxy_chain="$(resolve_effective_proxy_chain "${target_fields[proxyJump]}")" || return 1
	fi

	build_deploy_ssh_contexts \
		"${role_host}" \
		"${target_fields[target]}" \
		"${port}" \
		"${target_fields[bootstrapPort]:-${port}}" \
		"${target_fields[knownHosts]:-}" \
		"${effective_proxy_chain}" \
		"${target_fields[proxyCommand]:-}" \
		"${target_fields[keyPath]:-}" \
		"${target_fields[bootstrapKeyPath]:-}" \
		prhsc_ssh_opts_out_ref \
		prhsc_nix_sshopts_out_ref \
		bootstrap_ssh_opts \
		bootstrap_nix_sshopts || return 1

	# shellcheck disable=SC2034
	prhsc_ssh_target_out_ref="${target_fields[user]}@${target_fields[target]}"
}

prepare_build_host_store_context() {
	local build_host="$1"
	# shellcheck disable=SC2178,SC2034
	local -n pbhsc_store_uri_out_ref="$2" pbhsc_nix_sshopts_out_ref="$3"
	local ssh_target=""
	local -a ssh_opts=()

	prepare_role_host_ssh_context \
		"${build_host}" \
		ssh_target \
		ssh_opts \
		pbhsc_nix_sshopts_out_ref || return 1

	# shellcheck disable=SC2034
	pbhsc_store_uri_out_ref="$(format_ssh_store_uri "${ssh_target}")"
}

prewarm_build_host_control_master() {
	local ssh_target="" nix_sshopts="" control_path=""
	local -a ssh_opts=()

	[ "${BUILD_HOST}" != "local" ] || return 0
	[ "${DRY_RUN}" -eq 0 ] || return 0

	prepare_role_host_ssh_context "${BUILD_HOST}" ssh_target ssh_opts nix_sshopts || return 0
	control_path="$(control_master_socket_path "${BUILD_HOST}" primary)"
	if ssh "${ssh_opts[@]}" -O check "${ssh_target}" >/dev/null 2>&1; then
		return 0
	fi
	rm -f "${control_path}" 2>/dev/null || true
	if ! ssh "${ssh_opts[@]}" -M -N -f "${ssh_target}" >/dev/null 2>&1; then
		rm -f "${control_path}" 2>/dev/null || true
		echo "warning: unable to prewarm SSH control master for ${BUILD_HOST}; continuing without prewarm" >&2
	fi
}

run_build_host_command_once() {
	local target_cmd="$1" ssh_target="" nix_sshopts="" wrapped_cmd=""
	local -a ssh_opts=()

	prepare_role_host_ssh_context "${BUILD_HOST}" ssh_target ssh_opts nix_sshopts || return 1
	wrapped_cmd="$(build_remote_runtime_command "${target_cmd}")"
	# shellcheck disable=SC2029
	ssh "${ssh_opts[@]}" "${ssh_target}" "${wrapped_cmd}"
}

run_build_host_command_with_retry() {
	# shellcheck disable=SC2034
	local -n rbhc_output_out_ref="$1"
	local retry_label="$2" target_cmd="$3"
	local heartbeat_pid="" rc=0

	heartbeat_pid="$(start_remote_build_heartbeat "${retry_label}" || true)"
	if retry_transport_stdout_capture \
		rbhc_output_out_ref \
		"${retry_label}" \
		"" \
		run_build_host_command_once \
		"${target_cmd}"; then
		rc=0
	else
		rc="$?"
	fi
	stop_remote_build_heartbeat "${heartbeat_pid}"
	return "${rc}"
}

build_host_lease_remote_command() {
	local mode="$1"
	shift
	# shellcheck disable=SC2016
	local lease_script='set -Eeuo pipefail
mode="$1"
flock_program="$2"
lock_target="$3"
shift 3
exec 9<"$lock_target"
"$flock_program" --shared 9
case "$mode" in
hold)
	[ "$#" -eq 0 ] || exit 2
	printf "READY\n"
	while IFS= read -r -t 45 heartbeat; do
		[ "$heartbeat" = PING ] || exit 2
		printf "PONG\n"
	done
	;;
run)
	[ "$#" -gt 0 ] || exit 2
	exec "$@"
	;;
*) exit 2 ;;
esac'
	local -a command=(
		"${REMOTE_SYSTEM_BASH}"
		-c
		"${lease_script}"
		nixbot-build-lease
		"${mode}"
		"${REMOTE_SYSTEM_FLOCK}"
		"${REMOTE_NIX_STORE_LOCK_TARGET}"
		"$@"
	)

	shell_quote_argv "${command[@]}"
}

write_build_host_lease_state() {
	local state="$1" epoch="${2:-0}" session_pid="${3:-}" state_tmp=""

	[ -n "${BUILD_HOST_LEASE_STATE_FILE}" ] || return 1
	state_tmp="${BUILD_HOST_LEASE_STATE_FILE}.$$.$RANDOM"
	printf '%s %s%s\n' "${state}" "${epoch}" "${session_pid:+ ${session_pid}}" >"${state_tmp}"
	mv -f "${state_tmp}" "${BUILD_HOST_LEASE_STATE_FILE}"
}

wait_for_build_host_lease() {
	local epoch_out_name="${1:-}" state="" lease_epoch="" session_pid=""

	[ "${BUILD_HOST}" != "local" ] || return 0
	[ -n "${BUILD_HOST_LEASE_PID}" ] || {
		echo "Remote build lease is not running for ${BUILD_HOST}" >&2
		return 1
	}
	while kill -0 "${BUILD_HOST_LEASE_PID}" 2>/dev/null; do
		read -r state lease_epoch session_pid <"${BUILD_HOST_LEASE_STATE_FILE}" 2>/dev/null || true
		case "${state}" in
		ready)
			[[ "${lease_epoch}" =~ ^[1-9][0-9]*$ ]] || continue
			[ -z "${epoch_out_name}" ] || printf -v "${epoch_out_name}" '%s' "${lease_epoch}"
			return 0
			;;
		failed) break ;;
		esac
		if cancel_requested; then
			return "${NIXBOT_CANCEL_EXIT_STATUS}"
		fi
		sleep 0.1
	done
	echo "Unable to hold the remote build lease on ${BUILD_HOST}" >&2
	return 1
}

build_host_lease_owner_is_alive() {
	local owner_pid="$1" owner_start_time="$2" current_start_time=""

	current_start_time="$(awk '{ print $22 }' "/proc/${owner_pid}/stat" 2>/dev/null || true)"
	[ -n "${current_start_time}" ] && [ "${current_start_time}" = "${owner_start_time}" ]
}

build_host_lease_heartbeat() {
	local owner_pid="$1" owner_start_time="$2"
	local interval="${BUILD_HOST_LEASE_HEARTBEAT_SECS}"

	while build_host_lease_owner_is_alive "${owner_pid}" "${owner_start_time}"; do
		printf 'PING\n' || return 0
		sleep "${interval}"
	done
}

build_host_lease_supervisor() {
	local owner_pid="$1" owner_start_time="$2" ssh_target="$3"
	shift 3
	local attempt=1 rc=0 retry_sleep_secs=0 response_file="" session_pid=""
	local epoch=0 lease_cmd="" ready_seen=0
	local -a ssh_opts=("$@")

	trap '[ -z "${session_pid}" ] || terminate_pid_tree "${session_pid}" TERM; exit 0' TERM INT
	lease_cmd="$(build_host_lease_remote_command hold)"
	while build_host_lease_owner_is_alive "${owner_pid}" "${owner_start_time}"; do
		write_build_host_lease_state starting "${epoch}" || return 1
		response_file="$(tmp_runtime_mktemp stdout "build-lease.${attempt}.XXXXXX")"
		: >"${response_file}"
		(
			# shellcheck disable=SC2029
			build_host_lease_heartbeat "${owner_pid}" "${owner_start_time}" |
				ssh "${ssh_opts[@]}" "${ssh_target}" "${lease_cmd}"
		) >"${response_file}" &
		session_pid="$!"
		write_build_host_lease_state starting "${epoch}" "${session_pid}" || return 1
		ready_seen=0
		while :; do
			if grep -Fxq READY "${response_file}" 2>/dev/null; then
				ready_seen=1
				break
			fi
			kill -0 "${session_pid}" 2>/dev/null || break
			sleep 0.1
		done

		if [ "${ready_seen}" -eq 1 ] && kill -0 "${session_pid}" 2>/dev/null; then
			epoch=$((epoch + 1))
			write_build_host_lease_state ready "${epoch}" "${session_pid}" || return 1
			# A live session earns a fresh retry budget. SSH ServerAlive detects a
			# dead transport; the inline protocol's heartbeat timeout releases its
			# lock independently if the client disappears.
			attempt=1
		else
			terminate_pid_tree "${session_pid}" TERM
		fi
		if wait "${session_pid}"; then
			rc=0
		else
			rc="$?"
		fi
		write_build_host_lease_state lost "${epoch}" || return 1
		if ! build_host_lease_owner_is_alive "${owner_pid}" "${owner_start_time}"; then
			return 0
		fi
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		if [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			write_build_host_lease_state failed "${epoch}" || true
			return 1
		fi
		attempt=$((attempt + 1))
		retry_sleep_secs="$(transport_retry_backoff_seconds "${attempt}")"
		echo "Remote build lease on ${BUILD_HOST} disconnected; reacquiring (${attempt}/${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}) in ${retry_sleep_secs}s" >&2
		sleep_for_retry_or_signal "${retry_sleep_secs}" || return "$?"
	done
}

start_build_host_lease() {
	local ssh_target="" nix_sshopts="" owner_start_time=""
	local -a ssh_opts=() isolated_ssh_opts=()

	[ "${BUILD_HOST}" != "local" ] || return 0
	ensure_tmp_dir
	BUILD_HOST_LEASE_STATE_FILE="$(runtime_state_file build-host-lease)"
	owner_start_time="$(awk '{ print $22 }' "/proc/$$/stat")"
	prepare_role_host_ssh_context "${BUILD_HOST}" ssh_target ssh_opts nix_sshopts || return 1
	ssh_opts_without_control_master isolated_ssh_opts "${ssh_opts[@]}"
	write_build_host_lease_state starting 0 || return 1
	build_host_lease_supervisor \
		"$$" \
		"${owner_start_time}" \
		"${ssh_target}" \
		"${isolated_ssh_opts[@]}" &
	BUILD_HOST_LEASE_PID="$!"
	if wait_for_build_host_lease; then
		return 0
	fi
	stop_build_host_lease
	return 1
}

stop_build_host_lease() {
	local lease_pid="${BUILD_HOST_LEASE_PID:-}" state="" epoch="" session_pid=""

	[ -n "${lease_pid}" ] || return 0
	read -r state epoch session_pid <"${BUILD_HOST_LEASE_STATE_FILE}" 2>/dev/null || true
	if [[ "${session_pid}" =~ ^[1-9][0-9]*$ ]]; then
		terminate_pid_tree "${session_pid}" TERM
	fi
	kill -TERM "${lease_pid}" 2>/dev/null || true
	wait "${lease_pid}" 2>/dev/null || true
	BUILD_HOST_LEASE_PID=""
	BUILD_HOST_LEASE_STATE_FILE=""
}

host_build_plan_file() {
	local node="$1"

	[ -n "${NIXBOT_BUILD_PLAN_DIR}" ] || return 1
	printf '%s/%s.drv-path\n' "${NIXBOT_BUILD_PLAN_DIR}" "${node}"
}

resolve_host_build_drv_path() {
	local node="$1" plan_file="" drv_path=""

	plan_file="$(host_build_plan_file "${node}")" || {
		echo "Build plan directory is not initialized" >&2
		return 1
	}
	if [ ! -s "${plan_file}" ]; then
		echo "Build plan missing for ${node}: ${plan_file}" >&2
		return 1
	fi
	drv_path="$(cat "${plan_file}")"
	if [ -z "${drv_path}" ]; then
		echo "Build plan is empty for ${node}: ${plan_file}" >&2
		return 1
	fi
	printf '%s\n' "${drv_path}"
}

build_drv_output_installable() {
	local drv_path="$1"

	printf '%s^out\n' "${drv_path}"
}

host_build_plan_status_file() {
	local node="$1"

	[ -n "${NIXBOT_BUILD_PLAN_DIR}" ] || return 1
	printf '%s/%s.rc\n' "${NIXBOT_BUILD_PLAN_DIR}" "${node}"
}

host_build_plan_cache_root() {
	local cache_home=""

	if [ -n "${NIXBOT_BUILD_PLAN_CACHE_DIR:-}" ]; then
		printf '%s\n' "${NIXBOT_BUILD_PLAN_CACHE_DIR}"
		return 0
	fi
	cache_home="${XDG_CACHE_HOME:-}"
	if [ -z "${cache_home}" ]; then
		[ -n "${HOME:-}" ] || return 1
		cache_home="${HOME}/.cache"
	fi
	printf '%s/nixbot/build-plans/v1\n' "${cache_home}"
}

build_plan_cache_enabled() {
	parse_bool_env "${BUILD_PLAN_CACHE_ENABLED}"
}

build_plan_cache_context_key() {
	local head="" index_tree="" nix_version="" key_input=""

	if [ "${NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY}" = "__disabled__" ]; then
		return 1
	fi
	if [ -n "${NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY}" ]; then
		printf '%s\n' "${NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY}"
		return 0
	fi
	build_plan_cache_enabled || return 1
	git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
	git update-index --refresh >/dev/null 2>&1 || return 1
	[ -z "$(git diff --name-only --diff-filter=U)" ] || return 1
	if ! git diff --quiet; then
		return 1
	fi

	head="$(git rev-parse HEAD)" || return 1
	index_tree="$(git write-tree)" || return 1
	nix_version="$(nix --version)"
	key_input="$(
		printf 'schema=build-plan-v1\n'
		printf 'nix=%s\n' "${nix_version}"
		printf 'head=%s\n' "${head}"
		printf 'indexTree=%s\n' "${index_tree}"
	)"
	NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY="$(printf '%s' "${key_input}" | sha256sum | awk '{print $1}')"
	printf '%s\n' "${NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY}"
}

prepare_build_plan_cache_context() {
	if ! build_plan_cache_context_key >/dev/null; then
		NIXBOT_BUILD_PLAN_CACHE_CONTEXT_KEY="__disabled__"
	fi
}

host_build_plan_cache_file() {
	local node="$1" configuration="" cache_root="" context_key="" safe_node=""

	cache_root="$(host_build_plan_cache_root)" || return 1
	context_key="$(build_plan_cache_context_key)" || return 1
	configuration="$(host_nix_config_for "${node}")"
	safe_node="$(tr -c 'a-zA-Z0-9._-' '_' <<<"${node}--${configuration}")"
	printf '%s/%s/%s.drv-path\n' "${cache_root}" "${context_key}" "${safe_node}"
}

read_cached_host_build_plan() {
	local node="$1" cache_file="" drv_path=""

	cache_file="$(host_build_plan_cache_file "${node}")" || return 1
	[ -s "${cache_file}" ] || return 1
	drv_path="$(<"${cache_file}")"
	case "${drv_path}" in
	/nix/store/*.drv) ;;
	*) return 1 ;;
	esac
	[ -e "${drv_path}" ] || return 1
	printf '%s\n' "${drv_path}"
}

write_cached_host_build_plan() {
	local node="$1" drv_path="$2" cache_file="" cache_tmp=""

	cache_file="$(host_build_plan_cache_file "${node}")" || return 0
	mkdir -p "$(dirname "${cache_file}")"
	cache_tmp="${cache_file}.$$"
	printf '%s\n' "${drv_path}" >"${cache_tmp}"
	mv -f "${cache_tmp}" "${cache_file}"
}

validate_build_plan_drv_path() {
	local node="$1" drv_path="$2"

	case "${drv_path}" in
	/nix/store/*.drv) ;;
	*)
		echo "Build plan for ${node} did not evaluate to a derivation path: ${drv_path}" >&2
		return 1
		;;
	esac
}

eval_host_build_plan_drv_path() {
	local node="$1" configuration="" drv_path="" rc=0

	configuration="$(host_nix_config_for "${node}")"

	if ! run_supervised_stdout_capture drv_path "" \
		nix eval "${NIXBOT_BUILD_PLAN_NIX_ARGS[@]}" --raw --no-write-lock-file ".#${NIXBOT_BUILD_PLAN_ATTR_BASE}.${configuration}.${NIXBOT_BUILD_PLAN_ATTR_SUFFIX}"; then
		rc="$?"
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		echo "Build plan evaluation failed for ${node}" >&2
		return 1
	fi
	validate_build_plan_drv_path "${node}" "${drv_path}" || return 1
	printf '%s\n' "${drv_path}"
}

select_build_plan_attr_base() {
	# shellcheck disable=SC2034
	local plans_json=""

	if run_supervised_stdout_capture plans_json "" \
		nix eval "${NIXBOT_BUILD_PLAN_NIX_ARGS[@]}" --json --no-write-lock-file .#nixbot.plans --apply builtins.attrNames; then
		NIXBOT_BUILD_PLAN_ATTR_BASE="nixbot.plans"
		NIXBOT_BUILD_PLAN_ATTR_SUFFIX="drvPath"
		return 0
	fi

	NIXBOT_BUILD_PLAN_ATTR_BASE="nixosConfigurations"
	NIXBOT_BUILD_PLAN_ATTR_SUFFIX="config.system.build.toplevel.drvPath"
	echo "nixbot: flake out nixbot.plans unavailable; using fallback" >&2
}

resolve_host_build_plan_drv_path() {
	local node="$1" drv_path=""

	if drv_path="$(read_cached_host_build_plan "${node}")"; then
		echo "Build plan cache hit for ${node}" >&2
		printf '%s\n' "${drv_path}"
		return 0
	fi

	echo "Run: nix eval" >&2
	drv_path="$(eval_host_build_plan_drv_path "${node}")" || return "$?"
	write_cached_host_build_plan "${node}" "${drv_path}"
	printf '%s\n' "${drv_path}"
}

run_build_plan_job() {
	local node="$1" plan_file="$2" status_file="$3"
	local drv_path="" rc=0

	(
		set +e
		if [ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ]; then
			drv_path="$(resolve_host_build_plan_drv_path "${node}" 2> >(host_log_filter "${node}" build >&2))"
		else
			drv_path="$(resolve_host_build_plan_drv_path "${node}")"
		fi
		rc="$?"
		if [ "${rc}" = "0" ]; then
			printf '%s\n' "${drv_path}" >"${plan_file}"
		fi
		write_status_file "${status_file}" "${rc}"
		exit "${rc}"
	)
}

prepare_build_plan() {
	local node="" plan_file="" status_file="" status="" build_plan_jobs="$#" active_jobs=0 phase_rc=0
	local build_plan_start_epoch="" duration_secs=""

	[ "$#" -gt 0 ] || return 0
	if [ "${BUILD_PLAN_JOBS}" -lt "${build_plan_jobs}" ]; then
		build_plan_jobs="${BUILD_PLAN_JOBS}"
	fi
	if [ "${build_plan_jobs}" -gt 1 ]; then
		NIXBOT_BUILD_PLAN_NIX_ARGS=(--option eval-cache false)
	else
		NIXBOT_BUILD_PLAN_NIX_ARGS=()
	fi

	NIXBOT_BUILD_PLAN_DIR="$(tmp_runtime_dir_path build-plans)"
	mkdir -p "${NIXBOT_BUILD_PLAN_DIR}"

	log_section "Phase: Build Plan"
	build_plan_start_epoch="$(date +%s)"
	select_build_plan_attr_base
	prepare_build_plan_cache_context
	echo "Evaluating build plan for selected hosts (${build_plan_jobs} job(s)).." >&2
	for node in "$@"; do
		[ -n "${node}" ] || continue
		plan_file="$(host_build_plan_file "${node}")" || return 1
		status_file="$(host_build_plan_status_file "${node}")" || return 1
		if [ "${build_plan_jobs}" -gt 1 ]; then
			run_build_plan_job "${node}" "${plan_file}" "${status_file}" &
			active_jobs=$((active_jobs + 1))
			if ! wait_for_job_slot active_jobs "${build_plan_jobs}"; then
				phase_rc="$?"
				return "${phase_rc}"
			fi
			continue
		fi

		run_build_plan_job "${node}" "${plan_file}" "${status_file}"
		if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
			echo "Build plan failed for ${node}: no status recorded" >&2
			return 1
		fi
		if [ "${status}" != "0" ]; then
			echo "Build plan failed for ${node}" >&2
			if is_signal_exit_status "${status}"; then
				return "${status}"
			fi
			return 1
		fi
	done

	if [ "${build_plan_jobs}" -gt 1 ]; then
		if ! drain_job_slots active_jobs; then
			phase_rc="$?"
			return "${phase_rc}"
		fi
	fi

	for node in "$@"; do
		status_file="$(host_build_plan_status_file "${node}")" || return 1
		if ! status="$(read_status_file "${status_file}" 2>/dev/null)"; then
			echo "Build plan failed for ${node}: no status recorded" >&2
			return 1
		fi
		if [ "${status}" != "0" ]; then
			echo "Build plan failed for ${node}" >&2
			if is_signal_exit_status "${status}"; then
				return "${status}"
			fi
			return 1
		fi
		plan_file="$(host_build_plan_file "${node}")" || return 1
		if [ ! -s "${plan_file}" ]; then
			echo "Build plan did not include ${node}" >&2
			return 1
		fi
	done
	duration_secs="$(elapsed_seconds "${build_plan_start_epoch}")"
	echo "Build plan duration: $(format_duration "${duration_secs}")" >&2
}

copy_build_drv_to_remote_store() {
	local drv_path="$1" store_uri="$2" nix_sshopts="$3" copy_output=""
	local -a copy_cmd=()

	copy_cmd=(nix copy --to "${store_uri}" "${drv_path}")
	echo "Copying planned derivation to ${BUILD_HOST}: ${drv_path}" >&2
	run_remote_store_command_with_retry \
		copy_output \
		"Build derivation copy to ${BUILD_HOST}" \
		"${nix_sshopts}" \
		"" \
		"" \
		-- \
		"${copy_cmd[@]}" || return "$?"
	: "${copy_output}"
}

validate_remote_build_output_path() {
	local node="$1" out_path="$2" expected_path="${3:-}"

	case "${out_path}" in
	/nix/store/*) ;;
	*)
		echo "Remote build produced an invalid output path for ${node}: ${out_path}" >&2
		return 1
		;;
	esac
	if [[ "${out_path}" == *$'\n'* ]]; then
		echo "Remote build produced multiple output paths for ${node}" >&2
		return 1
	fi
	if [ -n "${expected_path}" ] && [ "${out_path}" != "${expected_path}" ]; then
		echo "Remote build output changed for ${node}: expected ${expected_path}, got ${out_path}" >&2
		return 1
	fi
}

realize_remote_build_output_guarded() {
	# shellcheck disable=SC2034
	local -n rrbo_out_path_out_ref="$1"
	local node="$2" expected_path="${3:-}" drv_path="" build_installable=""
	local store_uri="" nix_sshopts="" target_cmd="" realized_path="" rc=0
	local -a build_cmd=()

	drv_path="$(resolve_host_build_drv_path "${node}")" || return 1
	build_installable="$(build_drv_output_installable "${drv_path}")"
	prepare_build_host_store_context "${BUILD_HOST}" store_uri nix_sshopts || return 1
	copy_build_drv_to_remote_store "${drv_path}" "${store_uri}" "${nix_sshopts}" || return 1

	build_cmd=(
		nix
		build
		"${NIXBOT_BUILD_NIX_ARGS[@]}"
		--eval-store
		auto
		--print-out-paths
		--no-link
		--fallback
	)
	if [ "${BUILD_LOGS}" -eq 1 ]; then
		build_cmd+=(-L)
	fi
	build_cmd+=("${build_installable}")
	target_cmd="$(build_host_lease_remote_command run "${build_cmd[@]}")"
	if run_build_host_command_with_retry \
		realized_path \
		"Remote build on ${BUILD_HOST}" \
		"${target_cmd}"; then
		rc=0
	else
		rc="$?"
		return "${rc}"
	fi
	validate_remote_build_output_path "${node}" "${realized_path}" "${expected_path}" || return 1
	# shellcheck disable=SC2034
	rrbo_out_path_out_ref="${realized_path}"
}

realize_remote_build_output_available() {
	# shellcheck disable=SC2034
	local -n rrboa_out_path_out_ref="$1"
	local node="$2" expected_path="${3:-}" available_path=""
	local before_epoch="" after_epoch="" attempt=1

	while :; do
		wait_for_build_host_lease before_epoch || return "$?"
		realize_remote_build_output_guarded available_path "${node}" "${expected_path}" || return "$?"
		[ -n "${expected_path}" ] || expected_path="${available_path}"
		wait_for_build_host_lease after_epoch || return "$?"
		if [ "${before_epoch}" = "${after_epoch}" ]; then
			# shellcheck disable=SC2034
			rrboa_out_path_out_ref="${available_path}"
			return 0
		fi
		if [ "${attempt}" -ge "${NIXBOT_TRANSPORT_RETRY_ATTEMPTS}" ]; then
			echo "Remote build lease changed repeatedly while recovering ${node}" >&2
			return 1
		fi
		attempt=$((attempt + 1))
		echo "Remote build lease changed; revalidating ${node} before distribution" >&2
	done
}

ensure_remote_build_output_available() {
	local node="$1" expected_path="$2" ignored_path=""

	realize_remote_build_output_available ignored_path "${node}" "${expected_path}" || return "$?"
	: "${ignored_path}"
}

run_nix_with_optional_sshopts() {
	local nix_sshopts="$1"
	shift

	if [ -n "${nix_sshopts}" ]; then
		env NIX_SSHOPTS="${nix_sshopts}" "$@"
	else
		"$@"
	fi
}

build_host() {
	local node="$1" result_link="${2:-}" drv_path="" build_installable="" out_path=""
	local rc=0
	local -a build_cmd=()

	log_host_stage "build" "${node}"
	echo "Starting local build" >&2
	drv_path="$(resolve_host_build_drv_path "${node}")" || return 1
	build_installable="$(build_drv_output_installable "${drv_path}")"
	build_cmd=(nix build "${NIXBOT_BUILD_NIX_ARGS[@]}" --print-out-paths)
	if [ "${BUILD_LOGS}" -eq 1 ]; then
		build_cmd+=(-L)
	fi
	if [ -n "${result_link}" ]; then
		build_cmd+=(-o "${result_link}")
	fi
	build_cmd+=("${build_installable}")
	if ! run_supervised_stdout_capture out_path "" "${build_cmd[@]}"; then
		rc="$?"
		echo "Build failed for ${node}" >&2
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		return 1
	fi

	[ -n "${out_path}" ] || {
		echo "Build produced no output path for ${node}" >&2
		return 1
	}

	echo "Built out path: ${out_path}" >&2
	if [ -n "${result_link}" ]; then
		echo "Result link: ${result_link}" >&2
	fi
	if ! nix path-info --closure-size --human-readable "${out_path}" >&2; then
		echo "Unable to resolve closure size for ${node}: ${out_path}" >&2
		return 1
	fi

	printf '%s\n' "${out_path}"
}

remote_build_host() {
	local node="$1" result_link="${2:-}" out_path="" store_uri="" nix_sshopts=""
	local rc=0

	log_host_stage "build" "${node}" "remote build"
	echo "Starting remote build on ${BUILD_HOST}" >&2
	if realize_remote_build_output_available out_path "${node}"; then
		rc=0
	else
		rc="$?"
	fi
	if [ "${rc}" -ne 0 ]; then
		echo "Remote build failed for ${node} on ${BUILD_HOST}" >&2
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		return 1
	fi

	[ -n "${out_path}" ] || {
		echo "Remote build produced no output path for ${node}" >&2
		return 1
	}
	echo "Built out path on ${BUILD_HOST}: ${out_path}" >&2
	if is_deploy_style_action; then
		require_remote_build_cache_for_deploy || return 1
	else
		prepare_build_host_store_context "${BUILD_HOST}" store_uri nix_sshopts || return 1
		copy_remote_build_closure_to_local_store "${node}" "${store_uri}" "${nix_sshopts}" "${out_path}" || return 1
		if [ -n "${result_link}" ]; then
			ln -sfn "${out_path}" "${result_link}"
			echo "Result link: ${result_link}" >&2
		fi
	fi

	printf '%s\n' "${out_path}"
}

dev_build_host() {
	local node="$1" drv_path="" build_installable="" out_path="" result_link=""
	local rc=0
	local -a build_cmd=()

	result_link="result-dev/${node}"

	log_host_stage "build" "${node}" "dev build"
	echo "Starting dev build: ${result_link}" >&2
	drv_path="$(resolve_host_build_drv_path "${node}")" || return 1
	build_installable="$(build_drv_output_installable "${drv_path}")"
	mkdir -p "$(dirname "${result_link}")"
	build_cmd=(nix build "${NIXBOT_BUILD_NIX_ARGS[@]}" --print-out-paths -o "${result_link}")
	if [ "${BUILD_LOGS}" -eq 1 ]; then
		build_cmd+=(-L)
	fi
	build_cmd+=("${build_installable}")
	if ! run_supervised_stdout_capture out_path "" "${build_cmd[@]}"; then
		rc="$?"
		echo "Dev build failed for ${node}" >&2
		if is_signal_exit_status "${rc}"; then
			return "${rc}"
		fi
		return 1
	fi

	[ -n "${out_path}" ] || {
		echo "Dev build produced no output path for ${node}" >&2
		return 1
	}

	echo "Built out path: ${out_path}" >&2
	echo "Result link: ${result_link}" >&2
	if ! nix path-info --closure-size --human-readable "${out_path}" >&2; then
		echo "Unable to resolve closure size for ${node}: ${out_path}" >&2
		return 1
	fi

	printf '%s\n' "${out_path}"
}

resolve_build_out_path() {
	local node="$1" result_link="${2:-}"

	if [ "${ACTION}" = "dev-build" ]; then
		dev_build_host "${node}"
	elif [ "${BUILD_HOST}" != "local" ]; then
		remote_build_host "${node}" "${result_link}"
	else
		build_host "${node}" "${result_link}"
	fi
}

run_build_phase() {
	require_build_strategy || return "$?"
	case "${BUILD_STRATEGY_EFFECTIVE}" in
	nix) run_nix_build_phase "$@" ;;
	agent) die "agent build strategy runs only through its own backend" ;;
	*) die "Unsupported resolved build strategy: ${BUILD_STRATEGY_EFFECTIVE}" ;;
	esac
}

run_nix_build_phase() {
	local build_jobs="$1" build_parallel="$2"
	local build_log_dir="$3" build_status_dir="$4" build_out_dir="$5" built_hosts_out_name="$7"
	local -n rbp_build_hosts_in_ref="$6"
	# shellcheck disable=SC2178
	local -n rbp_failed_hosts_out_ref="$8"

	local node="" active_jobs=0 status_file="" out_file="" log_file=""
	local phase_rc=0
	declare -A synchronous_build_set=()

	if [ "${build_parallel}" -eq 0 ] && [ "${#rbp_build_hosts_in_ref[@]}" -gt 1 ]; then
		log_grouped_phase_section "Phase: Build" "build" 1
	else
		log_grouped_phase_section "Phase: Build" "build" 0
	fi
	if [ "${build_parallel}" -eq 1 ]; then
		prewarm_build_host_control_master
	fi

	for node in "${rbp_build_hosts_in_ref[@]}"; do
		[ -n "${node}" ] || continue

		status_file="$(phase_dir_item_status_file "${build_status_dir}" "${node}")"
		out_file="${build_out_dir}/${node}.path"
		log_file=""
		if [ "${build_parallel}" -eq 1 ] && host_is_control_plane "${node}"; then
			if drain_job_slots active_jobs; then
				:
			else
				phase_rc="$?"
				log_group_scope_end
				return "${phase_rc}"
			fi
			run_build_job "${node}" "${out_file}" "${status_file}"
			synchronous_build_set["${node}"]=1
			if record_phase_status "${node}" "${status_file}" "${built_hosts_out_name}" "$8"; then
				:
			else
				phase_rc="$?"
				if is_signal_exit_status "${phase_rc}"; then
					log_group_scope_end
					return "${phase_rc}"
				fi
				break
			fi
			continue
		fi
		if [ "${build_parallel}" -eq 1 ]; then
			log_file="$(phase_dir_item_log_file "${build_log_dir}" "${node}")"
			run_build_job "${node}" "${out_file}" "${status_file}" "${log_file}" &
			active_jobs=$((active_jobs + 1))
			if wait_for_job_slot active_jobs "${build_jobs}"; then
				:
			else
				phase_rc="$?"
				log_group_scope_end
				return "${phase_rc}"
			fi
			continue
		fi

		run_build_job "${node}" "${out_file}" "${status_file}"
		if record_phase_status "${node}" "${status_file}" "${built_hosts_out_name}" "$8"; then
			:
		else
			phase_rc="$?"
			if is_signal_exit_status "${phase_rc}"; then
				log_group_scope_end
				return "${phase_rc}"
			fi
			break
		fi
	done

	if [ "${build_parallel}" -eq 1 ]; then
		if drain_job_slots active_jobs; then
			:
		else
			phase_rc="$?"
			log_group_scope_end
			return "${phase_rc}"
		fi
		for node in "${rbp_build_hosts_in_ref[@]}"; do
			[ -n "${node}" ] || continue
			status_file="$(phase_dir_item_status_file "${build_status_dir}" "${node}")"
			[ -z "${synchronous_build_set["${node}"]+x}" ] || continue
			if record_phase_status "${node}" "${status_file}" "${built_hosts_out_name}" "$8"; then
				:
			else
				phase_rc="$?"
				if is_signal_exit_status "${phase_rc}"; then
					log_group_scope_end
					return "${phase_rc}"
				fi
			fi
		done
	fi

	if [ "${#rbp_failed_hosts_out_ref[@]}" -gt 0 ]; then
		print_host_failures "Build phase failed" build "${build_log_dir}" "${build_status_dir}" "${rbp_failed_hosts_out_ref[@]}"
		log_group_scope_end
		return 1
	fi

	log_group_scope_end
	return 0
}

##### Snapshot Phase #####

run_snapshot_phase() {
	local snapshot_dir="$1" snapshot_log_dir="$2" snapshot_status_dir="$3"
	local verify_parallel="$4" verify_parallel_jobs="$5"
	local skipped_hosts_out_name="$7" snapshot_failed_hosts_out_name="$8" failed_hosts_out_name="$9"
	local -n rsp_level_groups_in_ref="$6"
	local level_group="" node="" wave_index=1
	local -a level_hosts=() snapshot_hosts=()

	[ "${DRY_RUN}" -eq 0 ] || return 0
	[ "${ROLLBACK_ON_FAILURE}" -eq 1 ] || return 0
	log_section "Phase: Snapshot"
	for level_group in "${rsp_level_groups_in_ref[@]}"; do
		mapfile -t level_hosts < <(jq -r '.[]' <<<"${level_group}")
		snapshot_hosts=()
		for node in "${level_hosts[@]}"; do
			[ -n "${node}" ] || continue
			host_deploy_stage_skipped "${node}" && continue
			snapshot_hosts+=("${node}")
		done
		[ "${#snapshot_hosts[@]}" -gt 0 ] || continue
		log_subsection "Snapshot Wave ${wave_index}: $(join_by_comma "${snapshot_hosts[@]}")"
		if ! ensure_deploy_wave_parent_readiness "${snapshot_hosts[@]}"; then
			for node in "${snapshot_hosts[@]}"; do
				append_unique_array_item "${snapshot_failed_hosts_out_name}" "${node}"
			done
			return 1
		fi
		if ! ensure_wave_snapshots \
			"${snapshot_dir}" "${snapshot_log_dir}" "${snapshot_status_dir}" \
			"${verify_parallel}" "${verify_parallel_jobs}" "${snapshot_hosts[@]}"; then
			if ! process_snapshot_wave_results \
				"${snapshot_dir}" "${snapshot_failed_hosts_out_name}" "${failed_hosts_out_name}" \
				"${skipped_hosts_out_name}" "${snapshot_hosts[@]}"; then
				return 1
			fi
		fi
		wave_index=$((wave_index + 1))
	done
	return 0
}

##### Acquire Phase #####

release_acquired_candidates() {
	local candidate_dir="$1" node="" system_path=""
	shift
	for node in "$@"; do
		[ -n "${node}" ] || continue
		[ -s "${candidate_dir}/${node}.path" ] || continue
		system_path="$(cat "${candidate_dir}/${node}.path")"
		if run_parented_host_operation_with_retry \
			"${node}" \
			"candidate lease cleanup" \
			prepare_host_transport_for_deploy \
			"${node}" \
			1 && set_candidate_lease release "${node}" "${system_path}"; then
			rm -f "${candidate_dir}/${node}.path"
		else
			echo "warning: candidate lease cleanup deferred for ${node}" >&2
		fi
	done
}

validate_acquired_candidate_records() {
	local candidate_dir="$1" build_out_dir="$2" failed_hosts_out_name="$3"
	local node="" candidate_file="" out_file="" candidate_path="" built_out_path=""
	local invalid=0
	shift 3

	for node in "$@"; do
		[ -n "${node}" ] || continue
		candidate_file="${candidate_dir}/${node}.path"
		out_file="${build_out_dir}/${node}.path"
		candidate_path=""
		built_out_path=""
		if [ -s "${candidate_file}" ]; then
			candidate_path="$(<"${candidate_file}")"
		fi
		if [ -s "${out_file}" ]; then
			built_out_path="$(<"${out_file}")"
		fi
		if [ -n "${candidate_path}" ] && [ "${candidate_path}" = "${built_out_path}" ]; then
			continue
		fi
		echo "Missing or stale acquired candidate for ${node}: ${candidate_file}" >&2
		append_unique_array_item "${failed_hosts_out_name}" "${node}"
		invalid=1
	done

	[ "${invalid}" -eq 0 ]
}

run_acquire_phase() {
	local acquire_parallel="$1" acquire_parallel_jobs="$2"
	local snapshot_dir="$3" acquire_log_dir="$4" acquire_status_dir="$5" build_out_dir="$6"
	local candidate_dir="$7" acquired_hosts_out_name="$9"
	local skipped_hosts_out_name="${10}" failed_hosts_out_name="${11}"
	local -n rap_level_groups_in_ref="$8"
	local -n rap_acquired_hosts_out_ref="${acquired_hosts_out_name}"
	local -n rap_failed_hosts_out_ref="${failed_hosts_out_name}"
	local level_group="" node="" active_jobs=0 phase_rc=0
	local status_file="" out_file="" log_file="" candidate_file="" failure_mode="plain"
	local -a level_hosts=() acquire_hosts=() started_hosts=()
	local -a completed_hosts=() optional_failed=() required_failed=()

	log_grouped_phase_section "Phase: Acquire" "acquire" "$([ "${acquire_parallel}" -eq 0 ] && printf 1 || printf 0)"
	for level_group in "${rap_level_groups_in_ref[@]}"; do
		mapfile -t level_hosts < <(jq -r '.[]' <<<"${level_group}")
		acquire_hosts=()
		for node in "${level_hosts[@]}"; do
			[ -n "${node}" ] || continue
			if host_deploy_stage_skipped "${node}"; then
				append_unique_array_item "${skipped_hosts_out_name}" "${node}"
				continue
			fi
			acquire_hosts+=("${node}")
		done
		mark_snapshot_matched_deploy_skips \
			"${snapshot_dir}" "${build_out_dir}" "${acquire_status_dir}" \
			"${skipped_hosts_out_name}" "${acquire_hosts[@]}"

		completed_hosts=()
		for node in "${acquire_hosts[@]}"; do
			array_contains "${node}" "${OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS[@]}" && continue
			snapshot_deploy_skip_marked "${snapshot_dir}" "${node}" && continue
			completed_hosts+=("${node}")
		done
		if [ "${#completed_hosts[@]}" -eq 0 ]; then
			echo "Skipping: No changed hosts" >&2
			continue
		fi
		if ! ensure_deploy_wave_parent_readiness "${completed_hosts[@]}"; then
			rap_failed_hosts_out_ref+=("${completed_hosts[@]}")
			print_host_failures \
				"Acquire phase failed during parent readiness" \
				plain "" "${completed_hosts[@]}"
			release_acquired_candidates "${candidate_dir}" "${rap_acquired_hosts_out_ref[@]}"
			log_group_scope_end
			return 1
		fi

		log_subsection "Acquire Wave: $(join_by_comma "${completed_hosts[@]}")"
		started_hosts=()
		active_jobs=0
		for node in "${completed_hosts[@]}"; do
			status_file="$(phase_dir_item_status_file "${acquire_status_dir}" "${node}")"
			out_file="${build_out_dir}/${node}.path"
			candidate_file="${candidate_dir}/${node}.path"
			log_file=""
			[ "${acquire_parallel}" -eq 0 ] || log_file="$(phase_dir_item_log_file "${acquire_log_dir}" "${node}")"
			run_acquire_job "${node}" "${out_file}" "${status_file}" "${candidate_file}" "${log_file}" &
			register_deploy_job_pid "${node}" "$!"
			started_hosts+=("${node}")
			active_jobs=$((active_jobs + 1))
			if wait_for_job_slot active_jobs "${acquire_parallel_jobs}"; then
				:
			else
				phase_rc="$?"
				release_acquired_candidates "${candidate_dir}" "${rap_acquired_hosts_out_ref[@]}" "${started_hosts[@]}"
				log_group_scope_end
				return "${phase_rc}"
			fi
		done
		if drain_job_slots active_jobs; then
			:
		else
			phase_rc="$?"
			release_acquired_candidates "${candidate_dir}" "${rap_acquired_hosts_out_ref[@]}" "${started_hosts[@]}"
			log_group_scope_end
			return "${phase_rc}"
		fi

		optional_failed=()
		required_failed=()
		if classify_completed_deploy_jobs \
			"${acquire_status_dir}" \
			"${acquired_hosts_out_name}" \
			"${skipped_hosts_out_name}" \
			optional_failed \
			required_failed \
			"${started_hosts[@]}"; then
			:
		else
			phase_rc="$?"
			release_acquired_candidates "${candidate_dir}" "${rap_acquired_hosts_out_ref[@]}" "${started_hosts[@]}"
			log_group_scope_end
			return "${phase_rc}"
		fi
		for node in "${optional_failed[@]}"; do
			[ -n "${node}" ] || continue
			echo "Optional acquisition failed for ${node}; excluding it from activation" >&2
		done
		release_acquired_candidates \
			"${candidate_dir}" "${optional_failed[@]}" "${required_failed[@]}"
		for node in "${optional_failed[@]}"; do
			[ -s "${candidate_dir}/${node}.path" ] || continue
			echo "Candidate lease cleanup failed for optional host ${node}; aborting before activation" >&2
			append_unique_array_item required_failed "${node}"
		done
		for node in "${required_failed[@]}"; do
			[ -n "${node}" ] && append_unique_array_item "${failed_hosts_out_name}" "${node}"
		done
		if [ "${#required_failed[@]}" -gt 0 ]; then
			[ "${acquire_parallel}" -eq 0 ] || failure_mode="deploy"
			print_host_failures "Acquire phase failed" "${failure_mode}" "${acquire_log_dir}" "${required_failed[@]}"
			release_acquired_candidates "${candidate_dir}" "${rap_acquired_hosts_out_ref[@]}"
			log_group_scope_end
			return 1
		fi
	done
	log_group_scope_end
	return 0
}

##### Deploy Phase #####

run_deploy_phase() {
	local deploy_parallel="$1" deploy_parallel_jobs="$2"
	local snapshot_dir="$3" deploy_log_dir="$4" deploy_status_dir="$5" build_out_dir="$6"
	local rollback_log_dir="$7" rollback_status_dir="$8"
	local deploy_skipped_hosts_out_name="${11}" candidate_dir="${13}"
	local -n rdp_level_groups_in_ref="$9"
	# shellcheck disable=SC2178
	local -n rdp_deploy_failed_hosts_out_ref="${12}"
	local -n rdp_acquired_hosts_in_ref="${14}"

	local level_group="" node="" active_jobs="" failed_node="" deploy_job_pid=""
	local -a level_hosts=() deploy_level_hosts=() deploy_started_hosts=() completed_deploy_hosts=()
	local status_file="" out_file="" log_file="" candidate_file=""
	local deploy_wave_failed=0 total_deploy_hosts=0 level_group_size=0 phase_rc=0

	local _success_hosts_out_name="${10}" _failed_hosts_out_name="${12}"

	# Invoke abort_deploy_on_signal with the fixed context for this deploy phase.
	_try_abort_wave() {
		local rc="$1"
		abort_deploy_on_signal \
			"${rc}" \
			"${snapshot_dir}" \
			"${deploy_status_dir}" \
			"${rollback_log_dir}" \
			"${rollback_status_dir}" \
			"${_success_hosts_out_name}" \
			"${deploy_skipped_hosts_out_name}" \
			"${_failed_hosts_out_name}" \
			"${deploy_level_hosts[@]}"
	}

	for level_group in "${rdp_level_groups_in_ref[@]}"; do
		[ -n "${level_group}" ] || continue
		level_group_size="$(jq 'length' <<<"${level_group}")"
		total_deploy_hosts=$((total_deploy_hosts + level_group_size))
	done

	if [ "${deploy_parallel}" -eq 0 ] && [ "${total_deploy_hosts}" -gt 1 ]; then
		log_grouped_phase_section "Phase: Deploy" "deploy" 1
	else
		log_grouped_phase_section "Phase: Deploy" "deploy" 0
	fi

	for level_group in "${rdp_level_groups_in_ref[@]}"; do
		mapfile -t level_hosts < <(jq -r '.[]' <<<"${level_group}")
		deploy_level_hosts=()
		for node in "${level_hosts[@]}"; do
			[ -n "${node}" ] || continue
			if host_deploy_stage_skipped "${node}"; then
				append_unique_array_item "${deploy_skipped_hosts_out_name}" "${node}"
				continue
			fi
			array_contains "${node}" "${rdp_acquired_hosts_in_ref[@]}" || continue
			deploy_level_hosts+=("${node}")
		done
		if [ "${#deploy_level_hosts[@]}" -eq 0 ]; then
			continue
		fi
		if ! ensure_deploy_wave_parent_readiness "${deploy_level_hosts[@]}"; then
			for node in "${deploy_level_hosts[@]}"; do
				append_unique_array_item "${_failed_hosts_out_name}" "${node}"
			done
			echo "Deploy phase failed while waiting on parent readiness barriers" >&2
			log_group_scope_end
			return 1
		fi
		completed_deploy_hosts=()
		for node in "${deploy_level_hosts[@]}"; do
			[ -n "${node}" ] || continue
			if [ ! -s "${candidate_dir}/${node}.path" ]; then
				echo "Acquired candidate record disappeared before deploy for ${node}" >&2
				append_unique_array_item "${_failed_hosts_out_name}" "${node}"
				log_group_scope_end
				return 1
			fi
			completed_deploy_hosts+=("${node}")
		done
		if [ "${#completed_deploy_hosts[@]}" -eq 0 ]; then
			echo "Skipping: No changed hosts" >&2
			continue
		fi

		log_subsection "Deploy Wave: $(join_by_comma "${completed_deploy_hosts[@]}")"
		deploy_wave_failed=0
		deploy_started_hosts=()
		failed_node=""
		active_jobs=0

		for node in "${completed_deploy_hosts[@]}"; do
			[ -n "${node}" ] || continue

			status_file="$(phase_dir_item_status_file "${deploy_status_dir}" "${node}")"
			out_file="${build_out_dir}/${node}.path"
			candidate_file="${candidate_dir}/${node}.path"
			log_file=""
			if [ "${deploy_parallel}" -eq 1 ]; then
				log_file="$(phase_dir_item_log_file "${deploy_log_dir}" "${node}")"
				mark_deploy_job_started
				run_deploy_job "${node}" "${out_file}" "${status_file}" "${log_file}" "${candidate_file}" &
				deploy_job_pid="$!"
				register_deploy_job_pid "${node}" "${deploy_job_pid}"
				deploy_started_hosts+=("${node}")
				active_jobs=$((active_jobs + 1))
				if wait_for_job_slot active_jobs "${deploy_parallel_jobs}"; then
					:
				else
					phase_rc="$?"
					_try_abort_wave "${phase_rc}"
					phase_rc="$?"
					log_group_scope_end
					return "${phase_rc}"
				fi
				if failed_node="$(find_completed_required_deploy_failure "${deploy_status_dir}" "${deploy_started_hosts[@]}")"; then
					terminate_pre_activation_deploy_jobs "${failed_node}"
					deploy_wave_failed=1
					break
				fi
				continue
			fi

			mark_deploy_job_started
			run_deploy_job "${node}" "${out_file}" "${status_file}" "" "${candidate_file}" &
			deploy_job_pid="$!"
			register_deploy_job_pid "${node}" "${deploy_job_pid}"
			deploy_started_hosts+=("${node}")
			active_jobs=1
			if drain_job_slots active_jobs; then
				:
			else
				phase_rc="$?"
				_try_abort_wave "${phase_rc}"
				phase_rc="$?"
				log_group_scope_end
				return "${phase_rc}"
			fi
			if process_completed_deploy_wave_jobs \
				"${deploy_status_dir}" \
				"${snapshot_dir}" \
				"${rollback_log_dir}" \
				"${rollback_status_dir}" \
				"${_success_hosts_out_name}" \
				"${deploy_skipped_hosts_out_name}" \
				"${_failed_hosts_out_name}" \
				"${node}"; then
				:
			else
				phase_rc="$?"
				_try_abort_wave "${phase_rc}"
				phase_rc="$?"
				if is_signal_exit_status "${phase_rc}"; then
					log_group_scope_end
					return "${phase_rc}"
				fi
				deploy_wave_failed=1
				break
			fi
		done

		if [ "${deploy_parallel}" -eq 1 ]; then
			if drain_deploy_wave_job_slots active_jobs "${deploy_status_dir}" deploy_started_hosts failed_node; then
				:
			else
				phase_rc="$?"
				_try_abort_wave "${phase_rc}"
				phase_rc="$?"
				log_group_scope_end
				return "${phase_rc}"
			fi
			if [ -n "${failed_node}" ]; then
				deploy_wave_failed=1
			fi
			completed_deploy_hosts=()
			for node in "${deploy_started_hosts[@]}"; do
				[ -n "${node}" ] || continue
				if array_contains "${node}" "${OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS[@]}"; then
					continue
				fi
				if [ -e "$(deploy_pre_activation_cancel_marker_file "${node}")" ]; then
					continue
				fi
				completed_deploy_hosts+=("${node}")
			done
			if process_completed_deploy_wave_jobs \
				"${deploy_status_dir}" \
				"${snapshot_dir}" \
				"${rollback_log_dir}" \
				"${rollback_status_dir}" \
				"${_success_hosts_out_name}" \
				"${deploy_skipped_hosts_out_name}" \
				"${_failed_hosts_out_name}" \
				"${completed_deploy_hosts[@]}"; then
				:
			else
				phase_rc="$?"
				_try_abort_wave "${phase_rc}"
				phase_rc="$?"
				if is_signal_exit_status "${phase_rc}"; then
					log_group_scope_end
					return "${phase_rc}"
				fi
			fi
			if [ "${#rdp_deploy_failed_hosts_out_ref[@]}" -gt 0 ]; then
				deploy_wave_failed=1
			fi
		fi

		if [ "${deploy_wave_failed}" -eq 1 ]; then
			if [ "${deploy_parallel}" -eq 1 ]; then
				print_host_failures "Deploy phase failed" deploy "${deploy_log_dir}" "${rdp_deploy_failed_hosts_out_ref[@]}"
			else
				print_host_failures "Deploy phase failed" plain "" "${rdp_deploy_failed_hosts_out_ref[@]}"
			fi
			log_group_scope_end
			return 1
		fi

	done

	log_group_scope_end
	return 0
}

capture_current_run_summary_state() {
	local action="$1" selected_hosts_name="$2"
	local build_ok_hosts_name="$3" build_failed_hosts_name="$4" snapshot_failed_hosts_name="$5"
	local deploy_ok_hosts_name="$6" deploy_skipped_hosts_name="$7" deploy_failed_hosts_name="$8"

	set_run_summary_host_state \
		"${action}" \
		"${selected_hosts_name}" \
		FULLY_SKIPPED_HOSTS \
		"${build_ok_hosts_name}" \
		"${build_failed_hosts_name}" \
		"${snapshot_failed_hosts_name}" \
		"${deploy_ok_hosts_name}" \
		"${deploy_skipped_hosts_name}" \
		"${deploy_failed_hosts_name}" \
		OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS \
		OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS \
		OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS \
		ROLLBACK_OK_HOSTS \
		ROLLBACK_FAILED_HOSTS \
		DEPLOY_FAILED_ROLLBACK_OK_HOSTS \
		DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS \
		HEALTH_FAILED_HOSTS \
		HEALTH_FAILED_ROLLBACK_OK_HOSTS \
		HEALTH_FAILED_ROLLBACK_FAILED_HOSTS
}

run_hosts() {
	local selected_json="$1" runnable_selected_json=""
	# shellcheck disable=SC2034
	local -a selected_hosts=() failed_hosts=() successful_hosts=() built_hosts=()
	# shellcheck disable=SC2034
	local -a snapshot_failed_hosts=() deploy_skipped_hosts=() deploy_failed_hosts=()
	# shellcheck disable=SC2034
	local -a build_hosts=() level_groups=() bootstrap_ok_hosts=() bootstrap_failed_hosts=() acquired_hosts=()

	local build_log_dir="" build_status_dir="" snapshot_log_dir="" snapshot_status_dir=""
	local deploy_log_dir="" deploy_status_dir="" build_out_dir="" snapshot_dir=""
	local rollback_log_dir="" rollback_status_dir="" health_log_dir="" health_status_dir=""
	local acquire_log_dir="" acquire_status_dir="" candidate_dir=""
	local levels_json="" final_rc=0 build_parallel=0 deploy_parallel=0 verify_parallel=0
	local build_phase_start_epoch="" acquire_phase_start_epoch="" deploy_phase_start_epoch=""

	FULLY_SKIPPED_HOSTS=()
	# shellcheck disable=SC2034
	OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS=()
	# shellcheck disable=SC2034
	OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS=()
	# shellcheck disable=SC2034
	OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS=()
	# shellcheck disable=SC2034
	DEPLOY_FAILED_ROLLBACK_OK_HOSTS=()
	# shellcheck disable=SC2034
	DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS=()
	# shellcheck disable=SC2034
	HEALTH_FAILED_HOSTS=()
	# shellcheck disable=SC2034
	HEALTH_FAILED_ROLLBACK_OK_HOSTS=()
	# shellcheck disable=SC2034
	HEALTH_FAILED_ROLLBACK_FAILED_HOSTS=()
	runnable_selected_json="$(filter_runnable_hosts_json "${selected_json}")"
	json_array_to_bash_array "${runnable_selected_json}" selected_hosts

	if is_bootstrap_check_action; then
		if ! run_bootstrap_key_checks "${runnable_selected_json}" bootstrap_ok_hosts bootstrap_failed_hosts; then
			final_rc=1
		fi
		capture_current_run_summary_state \
			"${ACTION}" \
			selected_hosts \
			bootstrap_ok_hosts \
			bootstrap_failed_hosts \
			snapshot_failed_hosts \
			successful_hosts \
			deploy_skipped_hosts \
			deploy_failed_hosts
		return "${final_rc}"
	fi

	levels_json="$(selected_host_levels_json "${runnable_selected_json}")"
	levels_json="$(capacity_bound_host_levels_json "${levels_json}")"
	# Passed by name to the phase helpers.
	# shellcheck disable=SC2034
	mapfile -t level_groups < <(jq -c '.[]' <<<"${levels_json}")
	# shellcheck disable=SC2034
	json_array_to_bash_array "${runnable_selected_json}" build_hosts
	if [ "${BUILD_JOBS}" -gt 1 ]; then
		build_parallel=1
		NIXBOT_BUILD_NIX_ARGS=(--option eval-cache false)
	fi
	if [ "${NIXBOT_PARALLEL_JOBS}" -gt 1 ]; then
		deploy_parallel=1
	fi
	if [ "${NIXBOT_VERIFY_JOBS}" -gt 1 ]; then
		verify_parallel=1
	fi

	ensure_tmp_dir
	keep_diag_on_failure
	init_run_dirs \
		"${NIXBOT_DIAG_DIR}" \
		"${NIXBOT_TMP_DIR}" \
		build_log_dir \
		build_status_dir \
		snapshot_log_dir \
		snapshot_status_dir \
		deploy_log_dir \
		deploy_status_dir \
		build_out_dir \
		snapshot_dir \
		rollback_log_dir \
		rollback_status_dir \
		health_log_dir \
		health_status_dir \
		acquire_log_dir \
		acquire_status_dir \
		candidate_dir
	RUN_SUMMARY_BUILD_STATUS_DIR="${build_status_dir}"
	RUN_SUMMARY_DEPLOY_STATUS_DIR="${deploy_status_dir}"
	build_phase_start_epoch="$(date +%s)"
	if [ "${BUILD_HOST}" != "local" ] && ! start_build_host_lease; then
		final_rc=1
		for node in "${build_hosts[@]}"; do
			failed_hosts+=("${node}")
			write_status_file "$(phase_dir_item_status_file "${build_status_dir}" "${node}")" 1
		done
		RUN_SUMMARY_BUILD_DURATION_SECS="$(elapsed_seconds "${build_phase_start_epoch}")"
		echo "Build phase duration: $(format_duration "${RUN_SUMMARY_BUILD_DURATION_SECS}")" >&2
		capture_current_run_summary_state \
			"${ACTION}" \
			selected_hosts \
			built_hosts \
			failed_hosts \
			snapshot_failed_hosts \
			successful_hosts \
			deploy_skipped_hosts \
			deploy_failed_hosts
		return "${final_rc}"
	fi
	if ! prepare_build_plan "${build_hosts[@]}"; then
		final_rc=1
		for node in "${build_hosts[@]}"; do
			failed_hosts+=("${node}")
			write_status_file "$(phase_dir_item_status_file "${build_status_dir}" "${node}")" 1
		done
		RUN_SUMMARY_BUILD_DURATION_SECS="$(elapsed_seconds "${build_phase_start_epoch}")"
		echo "Build phase duration: $(format_duration "${RUN_SUMMARY_BUILD_DURATION_SECS}")" >&2
		stop_build_host_lease || true
		capture_current_run_summary_state \
			"${ACTION}" \
			selected_hosts \
			built_hosts \
			failed_hosts \
			snapshot_failed_hosts \
			successful_hosts \
			deploy_skipped_hosts \
			deploy_failed_hosts
		return "${final_rc}"
	fi
	if run_build_phase \
		"${BUILD_JOBS}" \
		"${build_parallel}" \
		"${build_log_dir}" \
		"${build_status_dir}" \
		"${build_out_dir}" \
		build_hosts \
		built_hosts \
		failed_hosts; then
		:
	else
		final_rc="$?"
		if is_signal_exit_status "${final_rc}"; then
			RUN_SUMMARY_BUILD_DURATION_SECS="$(elapsed_seconds "${build_phase_start_epoch}")"
			capture_current_run_summary_state \
				"${ACTION}" \
				selected_hosts \
				built_hosts \
				failed_hosts \
				snapshot_failed_hosts \
				successful_hosts \
				deploy_skipped_hosts \
				deploy_failed_hosts
			stop_build_host_lease || true
			return "${final_rc}"
		fi
	fi
	RUN_SUMMARY_BUILD_DURATION_SECS="$(elapsed_seconds "${build_phase_start_epoch}")"
	echo "Build phase duration: $(format_duration "${RUN_SUMMARY_BUILD_DURATION_SECS}")" >&2

	if is_host_build_only_action || [ "${final_rc}" -ne 0 ]; then
		stop_build_host_lease || true
		capture_current_run_summary_state \
			"${ACTION}" \
			selected_hosts \
			built_hosts \
			failed_hosts \
			snapshot_failed_hosts \
			successful_hosts \
			deploy_skipped_hosts \
			deploy_failed_hosts
		return "${final_rc}"
	fi

	failed_hosts=()
	successful_hosts=()
	if ! run_snapshot_phase \
		"${snapshot_dir}" "${snapshot_log_dir}" "${snapshot_status_dir}" \
		"${verify_parallel}" "${NIXBOT_VERIFY_JOBS}" level_groups \
		deploy_skipped_hosts snapshot_failed_hosts deploy_failed_hosts; then
		final_rc=1
		stop_build_host_lease || true
		capture_current_run_summary_state \
			"${ACTION}" selected_hosts built_hosts failed_hosts snapshot_failed_hosts \
			successful_hosts deploy_skipped_hosts deploy_failed_hosts
		return "${final_rc}"
	fi

	acquire_phase_start_epoch="$(date +%s)"
	if run_acquire_phase \
		"${deploy_parallel}" \
		"${NIXBOT_PARALLEL_JOBS}" \
		"${snapshot_dir}" \
		"${acquire_log_dir}" \
		"${acquire_status_dir}" \
		"${build_out_dir}" \
		"${candidate_dir}" \
		level_groups \
		acquired_hosts \
		deploy_skipped_hosts \
		deploy_failed_hosts; then
		:
	else
		final_rc="$?"
		release_acquired_candidates "${candidate_dir}" "${acquired_hosts[@]}"
		stop_build_host_lease || true
		capture_current_run_summary_state \
			"${ACTION}" selected_hosts built_hosts failed_hosts snapshot_failed_hosts \
			successful_hosts deploy_skipped_hosts deploy_failed_hosts
		return "${final_rc}"
	fi
	echo "Acquire phase duration: $(format_duration "$(elapsed_seconds "${acquire_phase_start_epoch}")")" >&2
	if ! validate_acquired_candidate_records \
		"${candidate_dir}" "${build_out_dir}" deploy_failed_hosts "${acquired_hosts[@]}"; then
		release_acquired_candidates "${candidate_dir}" "${acquired_hosts[@]}"
		stop_build_host_lease || true
		capture_current_run_summary_state \
			"${ACTION}" selected_hosts built_hosts failed_hosts snapshot_failed_hosts \
			successful_hosts deploy_skipped_hosts deploy_failed_hosts
		return 1
	fi
	# Every target candidate is now independently protected. No later phase
	# depends on the remote builder lease.
	stop_build_host_lease || true

	deploy_phase_start_epoch="$(date +%s)"
	if run_deploy_phase \
		"${deploy_parallel}" \
		"${NIXBOT_PARALLEL_JOBS}" \
		"${snapshot_dir}" \
		"${deploy_log_dir}" \
		"${deploy_status_dir}" \
		"${build_out_dir}" \
		"${rollback_log_dir}" \
		"${rollback_status_dir}" \
		level_groups \
		successful_hosts \
		deploy_skipped_hosts \
		deploy_failed_hosts \
		"${candidate_dir}" \
		acquired_hosts; then
		:
	else
		final_rc="$?"
		if is_signal_exit_status "${final_rc}"; then
			RUN_SUMMARY_DEPLOY_DURATION_SECS="$(elapsed_seconds "${deploy_phase_start_epoch}")"
			release_acquired_candidates "${candidate_dir}" "${acquired_hosts[@]}"
			capture_current_run_summary_state \
				"${ACTION}" \
				selected_hosts \
				built_hosts \
				failed_hosts \
				snapshot_failed_hosts \
				successful_hosts \
				deploy_skipped_hosts \
				deploy_failed_hosts
			stop_build_host_lease || true
			return "${final_rc}"
		fi
	fi
	RUN_SUMMARY_DEPLOY_DURATION_SECS="$(elapsed_seconds "${deploy_phase_start_epoch}")"
	release_acquired_candidates "${candidate_dir}" "${acquired_hosts[@]}"

	# Health check phase: verify user services are healthy after deploy.
	if [ "${DRY_RUN}" -eq 0 ] && [ "${#successful_hosts[@]}" -gt 0 ]; then
		if [ "${VERIFY_AFTER_DEPLOY}" -eq 0 ]; then
			log_section "Phase: Health Check"
			echo "Skipping post-deploy health checks (--no-verify)" >&2
		elif run_post_switch_health_check_phase \
			"${snapshot_dir}" \
			"${rollback_log_dir}" \
			"${rollback_status_dir}" \
			"${health_log_dir}" \
			"${health_status_dir}" \
			"${verify_parallel}" \
			"${NIXBOT_VERIFY_JOBS}" \
			successful_hosts; then
			:
		else
			final_rc="$?"
			if is_signal_exit_status "${final_rc}"; then
				capture_current_run_summary_state \
					"${ACTION}" \
					selected_hosts \
					built_hosts \
					failed_hosts \
					snapshot_failed_hosts \
					successful_hosts \
					deploy_skipped_hosts \
					deploy_failed_hosts
				return "${final_rc}"
			fi
		fi
	fi

	capture_current_run_summary_state \
		"${ACTION}" \
		selected_hosts \
		built_hosts \
		failed_hosts \
		snapshot_failed_hosts \
		successful_hosts \
		deploy_skipped_hosts \
		deploy_failed_hosts
	return "${final_rc}"
}

##### Terraform #####

load_cloudflare_tf_backend_runtime_secrets() {
	load_env_value_from_secret_file_if_unset "R2_ACCOUNT_ID" "${TF_R2_ACCOUNT_ID_PATH}"
	load_env_value_from_secret_file_if_unset "R2_STATE_BUCKET" "${TF_R2_STATE_BUCKET_PATH}"
	load_env_value_from_secret_file_if_unset "R2_ACCESS_KEY_ID" "${TF_R2_ACCESS_KEY_ID_PATH}"
	load_env_value_from_secret_file_if_unset "R2_SECRET_ACCESS_KEY" "${TF_R2_SECRET_ACCESS_KEY_PATH}"
}

load_cloudflare_tf_runtime_secrets() {
	load_env_value_from_secret_file_if_unset "CLOUDFLARE_API_TOKEN" "${TF_CLOUDFLARE_API_TOKEN_PATH}"
}

load_gcp_tf_backend_runtime_secrets() {
	load_env_value_from_secret_file_if_unset "GCP_STATE_BUCKET" "${TF_GCP_STATE_BUCKET_PATH}"
	load_env_value_from_secret_file_if_unset "GCP_BACKEND_IMPERSONATE_SERVICE_ACCOUNT" "${TF_GCP_BACKEND_IMPERSONATE_SERVICE_ACCOUNT_PATH}"
}

load_gcp_tf_runtime_secrets() {
	load_env_path_from_secret_file_if_unset "GOOGLE_APPLICATION_CREDENTIALS" "${TF_GCP_APPLICATION_CREDENTIALS_PATH}"
}

tf_backend_kind_for_project() {
	local project_name="$1" provider_name="${2:-}"

	if [ -z "${provider_name}" ]; then
		provider_name="$(tf_project_provider_from_name "${project_name}")"
	fi

	case "${project_name}" in
	gcp-bootstrap)
		printf 'r2\n'
		return 0
		;;
	esac

	case "${provider_name}" in
	cloudflare)
		printf 'r2\n'
		;;
	gcp)
		printf 'gcs\n'
		;;
	*)
		printf '\n'
		;;
	esac
}

load_tf_backend_runtime_secrets_for_kind() {
	local backend_kind="${1:-}"

	case "${backend_kind}" in
	r2)
		load_cloudflare_tf_backend_runtime_secrets
		;;
	gcs)
		load_gcp_tf_backend_runtime_secrets
		;;
	esac
}

load_tf_provider_runtime_secrets() {
	local provider_name="${1:-}"

	case "${provider_name}" in
	cloudflare)
		load_cloudflare_tf_runtime_secrets
		;;
	gcp)
		load_gcp_tf_runtime_secrets
		;;
	esac
}

require_tf_backend_runtime_env_for_kind() {
	local backend_kind="${1:-}"

	case "${backend_kind}" in
	r2)
		require_nonempty_env_var "R2_ACCOUNT_ID"
		require_nonempty_env_var "R2_STATE_BUCKET"
		require_nonempty_env_var "R2_ACCESS_KEY_ID"
		require_nonempty_env_var "R2_SECRET_ACCESS_KEY"
		;;
	gcs)
		require_nonempty_env_var "GCP_STATE_BUCKET"
		;;
	esac
}

require_tf_provider_runtime_env() {
	local provider_name="${1:-}"

	case "${provider_name}" in
	cloudflare)
		require_nonempty_env_var "CLOUDFLARE_API_TOKEN"
		;;
	gcp)
		require_existing_file_env_var "GOOGLE_APPLICATION_CREDENTIALS"
		;;
	esac
}

require_supported_tf_backend_for_project() {
	local project_name="$1" provider_name="${2:-}" backend_kind=""

	backend_kind="$(tf_backend_kind_for_project "${project_name}" "${provider_name}")"
	[ -n "${backend_kind}" ] || die "Unsupported Terraform backend for project: ${project_name}"
}

resolve_tf_backend_context_for_project() {
	local project_name="$1" provider_name="$2"
	local backend_kind="" backend_detail_1="" backend_detail_2=""

	backend_kind="$(tf_backend_kind_for_project "${project_name}" "${provider_name}")"

	case "${backend_kind}" in
	r2)
		backend_detail_1="$(tf_state_key_for_project "${project_name}")"
		backend_detail_2="$(tf_backend_endpoint)"
		;;
	gcs)
		backend_detail_1="$(gcp_state_prefix_for_project "${project_name}")"
		backend_detail_2="${GCP_BACKEND_IMPERSONATE_SERVICE_ACCOUNT:-}"
		;;
	esac

	printf '%s\n%s\n%s\n' "${backend_kind}" "${backend_detail_1}" "${backend_detail_2}"
}

append_tf_backend_config_args_for_project() {
	local -n atbcapfp_cmd_inout_ref="$1"
	local project_name="$2" provider_name="$3" backend_kind="" backend_detail_1="" backend_detail_2=""

	{
		read -r backend_kind
		read -r backend_detail_1
		read -r backend_detail_2
	} < <(resolve_tf_backend_context_for_project "${project_name}" "${provider_name}")

	case "${backend_kind}" in
	r2)
		atbcapfp_cmd_inout_ref+=(
			-backend-config="bucket=${R2_STATE_BUCKET}"
			-backend-config="key=${backend_detail_1}"
			-backend-config="region=auto"
			-backend-config="endpoint=${backend_detail_2}"
			-backend-config="access_key=${R2_ACCESS_KEY_ID}"
			-backend-config="secret_key=${R2_SECRET_ACCESS_KEY}"
			-backend-config="skip_credentials_validation=true"
			-backend-config="skip_region_validation=true"
			-backend-config="skip_requesting_account_id=true"
			-backend-config="use_path_style=true"
		)
		;;
	gcs)
		atbcapfp_cmd_inout_ref+=(
			-backend-config="bucket=${GCP_STATE_BUCKET}"
			-backend-config="prefix=${backend_detail_1}"
		)
		if [ -n "${backend_detail_2}" ]; then
			atbcapfp_cmd_inout_ref+=(-backend-config="impersonate_service_account=${backend_detail_2}")
		fi
		;;
	*)
		return 1
		;;
	esac
}

tf_project_name_from_dir() {
	basename "$1"
}

tf_project_provider_from_name() {
	local project_name="$1"
	printf '%s\n' "${project_name%-*}"
}

tf_project_names_for_phase() {
	local phase="$1" project_name=""

	if [ -n "${TF_WORK_DIR}" ]; then
		project_name="$(tf_project_name_from_dir "${TF_WORK_DIR}")"
		if [[ "${project_name}" == *-"${phase}" ]]; then
			printf '%s\n' "${project_name}"
		fi
		return 0
	fi

	for project_name in "${TF_PROJECT_NAMES[@]}"; do
		[ "$(tf_project_phase_from_name "${project_name}")" = "${phase}" ] || continue
		printf '%s\n' "${project_name}"
	done
}

tf_project_dir_from_name() {
	local project_name="$1"
	printf 'tf/%s\n' "${project_name}"
}

tf_project_dir_from_action() {
	local action="$1" project_name=""

	project_name="$(tf_action_project_name "${action}")" || return 1
	tf_project_dir_from_name "${project_name}"
}

tf_project_dirs_for_phase() {
	local phase="$1" project_name="" project_dir=""

	while IFS= read -r project_name; do
		[ -n "${project_name}" ] || continue
		project_dir="$(tf_project_dir_from_name "${project_name}")"
		[ -d "${project_dir}" ] || die "Configured Terraform project directory not found: ${project_dir}"
		printf '%s\n' "${project_dir}"
	done < <(tf_project_names_for_phase "${phase}")
}

tf_state_key_for_project() {
	local project_name="$1"

	if [ -n "${R2_STATE_KEY:-}" ]; then
		printf '%s\n' "${R2_STATE_KEY}"
		return 0
	fi

	printf '%s/terraform.tfstate\n' "${project_name}"
}

gcp_state_prefix_for_project() {
	local project_name="$1"

	if [ -n "${GCP_STATE_PREFIX:-}" ]; then
		printf '%s\n' "${GCP_STATE_PREFIX}"
		return 0
	fi

	printf '%s/terraform.tfstate\n' "${project_name}"
}

emit_tf_secret_paths_for_project() {
	local project_name="$1" provider_name=""

	provider_name="$(tf_project_provider_from_name "${project_name}")"

	[ -f "${TF_SECRETS_DIR}/${provider_name}.tfvars.age" ] && printf '%s\n' "${TF_SECRETS_DIR}/${provider_name}.tfvars.age"
	[ -d "${TF_SECRETS_DIR}/${provider_name}" ] && find "${TF_SECRETS_DIR}/${provider_name}" -type f -name '*.tfvars.age' | sort

	[ -f "${TF_SECRETS_DIR}/${project_name}.tfvars.age" ] && printf '%s\n' "${TF_SECRETS_DIR}/${project_name}.tfvars.age"
	[ -d "${TF_SECRETS_DIR}/${project_name}" ] && find "${TF_SECRETS_DIR}/${project_name}" -type f -name '*.tfvars.age' | sort
}

load_tf_runtime_secrets_for_project() {
	local project_name="$1" provider_name="" backend_kind=""

	provider_name="$(tf_project_provider_from_name "${project_name}")"
	backend_kind="$(tf_backend_kind_for_project "${project_name}" "${provider_name}")"
	load_tf_backend_runtime_secrets_for_kind "${backend_kind}"
	load_tf_provider_runtime_secrets "${provider_name}"
}

require_tf_runtime_env_for_project() {
	local project_name="$1" provider_name="" backend_kind=""

	provider_name="$(tf_project_provider_from_name "${project_name}")"
	backend_kind="$(tf_backend_kind_for_project "${project_name}" "${provider_name}")"
	require_tf_backend_runtime_env_for_kind "${backend_kind}"
	require_tf_provider_runtime_env "${provider_name}"
}

is_tf_candidate_path_for_project() {
	local phase="$1" project_name="$2" path="$3" provider_name=""

	provider_name="$(tf_project_provider_from_name "${project_name}")"

	case "${path}" in
	"tf/${project_name}" | "tf/${project_name}/"*) return 0 ;;
	"tf/modules/${provider_name}" | "tf/modules/${provider_name}/"*) return 0 ;;
	"data/secrets/globals/${provider_name}" | "data/secrets/globals/${provider_name}/"*) return 0 ;;
	"data/secrets/globals/tf/${provider_name}.tfvars.age") return 0 ;;
	"data/secrets/globals/tf/${provider_name}" | "data/secrets/globals/tf/${provider_name}/"*) return 0 ;;
	"data/secrets/globals/tf/${project_name}.tfvars.age") return 0 ;;
	"data/secrets/globals/tf/${project_name}" | "data/secrets/globals/tf/${project_name}/"*) return 0 ;;
	"data/secrets/globals/cloudflare/r2-account-id.key.age" | "data/secrets/globals/cloudflare/r2-state-bucket.key.age" | "data/secrets/globals/cloudflare/r2-access-key-id.key.age" | "data/secrets/globals/cloudflare/r2-secret-access-key.key.age") return 0 ;;
	esac

	if [ "${phase}" = "apps" ]; then
		case "${path}" in
		services | services/*) return 0 ;;
		esac
	fi

	return 1
}

resolve_tf_project_dir() {
	local project_dir="$1"

	if [[ "${project_dir}" != /* ]]; then
		project_dir="$(pwd -P)/${project_dir}"
	fi

	[ -d "${project_dir}" ] || die "Terraform directory not found: ${project_dir}"
	printf '%s\n' "${project_dir}"
}

resolve_tf_project_context() {
	local input_dir="$1" require_repo_project="${2:-1}"
	local project_dir="" project_name="" provider_name=""

	project_dir="$(resolve_tf_project_dir "${input_dir}")"

	project_name="$(tf_project_name_from_dir "${project_dir}")"
	if [[ "${project_name}" != *-* ]] || [ "$(basename "$(dirname "${project_dir}")")" != "tf" ]; then
		[ "${require_repo_project}" -eq 1 ] && return 1
		printf '%s\n%s\n%s\n' "${project_dir}" "" ""
		return 0
	fi

	provider_name="$(tf_project_provider_from_name "${project_name}")"
	printf '%s\n%s\n%s\n' "${project_dir}" "${project_name}" "${provider_name}"
}

prepare_tf_project_runtime() {
	local project_name="$1" provider_name=""

	provider_name="$(tf_project_provider_from_name "${project_name}")"

	prepare_tf_apps_project_runtime "${project_name}"
	require_supported_tf_backend_for_project "${project_name}" "${provider_name}"
	load_tf_runtime_secrets_for_project "${project_name}"
	require_tf_runtime_env_for_project "${project_name}"
}

tf_project_apps_package_dir() {
	local project_name="$1"
	local project_pkg_dir="pkgs/${project_name}"

	[[ "${project_name}" == *-apps ]] || return 1
	[ -f "${project_pkg_dir}/default.nix" ] || return 1

	printf '%s\n' "${project_pkg_dir}"
}

prepare_tf_apps_project_runtime() {
	local project_name="$1" project_pkg_dir=""

	if ! project_pkg_dir="$(tf_project_apps_package_dir "${project_name}")"; then
		return 0
	fi

	echo "Preparing Terraform apps package build: ${project_name}" >&2
	nix build --file "${project_pkg_dir}/default.nix" --no-link
}

emit_tf_var_secret_paths_for_project() {
	local project_name="$1" log_discovered_paths="${2:-0}" tf_var_path=""

	while IFS= read -r tf_var_path; do
		[ -n "${tf_var_path}" ] || continue
		if [ "${log_discovered_paths}" -eq 1 ]; then
			echo "Sensitive tfvars: ${tf_var_path}" >&2
		fi
		printf '%s\n' "${tf_var_path}"
	done < <(emit_tf_secret_paths_for_project "${project_name}" | sort -u)
}

materialize_tf_var_files_for_project() {
	local project_name="$1"
	local -n mtvffp_tf_var_files_out_ref="$2" mtvffp_discovered_tf_var_files_out_ref="$3"
	local log_discovered_paths="${4:-0}" tf_var_path="" resolved_tf_var_file=""

	mtvffp_tf_var_files_out_ref=()
	mtvffp_discovered_tf_var_files_out_ref=0

	ensure_tmp_dir
	while IFS= read -r tf_var_path; do
		mtvffp_discovered_tf_var_files_out_ref=$((mtvffp_discovered_tf_var_files_out_ref + 1))
		resolved_tf_var_file="$(resolve_runtime_key_file "${tf_var_path}")"
		if [ -f "${resolved_tf_var_file}" ]; then
			mtvffp_tf_var_files_out_ref+=("${resolved_tf_var_file}")
		elif [ "${log_discovered_paths}" -eq 1 ]; then
			echo "Sensitive tfvars: ${tf_var_path} not present" >&2
		fi
	done < <(emit_tf_var_secret_paths_for_project "${project_name}" "${log_discovered_paths}")
}

append_tf_var_files_to_cmd() {
	# shellcheck disable=SC2178
	local -n atvftc_cmd_inout_ref="$1"
	shift
	local tf_var_file=""

	for tf_var_file in "$@"; do
		atvftc_cmd_inout_ref+=("-var-file=${tf_var_file}")
	done
}

tf_project_requires_secret_tfvars() {
	local project_name="$1" project_dir=""

	project_dir="tf/${project_name}"
	[ -d "${project_dir}" ] || return 1

	grep -R -E -q \
		--include='*.tfvars' \
		'config_secret_refs|secret_[a-zA-Z0-9_]*refs?' \
		"${project_dir}"
}

tf_backend_endpoint() {
	printf 'https://%s.r2.cloudflarestorage.com\n' "${R2_ACCOUNT_ID}"
}

evaluate_tf_project_action_need() {
	local phase="$1" project_name="$2"
	local decision="" detail="" target_ref="" base_ref="" diff_output="" diff_status=0 path="" status_output="" status_path=""

	if [ "${TF_IF_CHANGED}" -eq 0 ]; then
		decision="run-force"
		printf '%s\n%s\n' "${decision}" "${detail}"
		return 0
	fi

	target_ref="${SHA:-HEAD}"
	if ! git rev-parse --verify "${target_ref}" >/dev/null 2>&1; then
		decision="run-target-unavailable"
		detail="${target_ref}"
		printf '%s\n%s\n' "${decision}" "${detail}"
		return 0
	fi

	if ! base_ref="$(resolve_tf_change_base_ref "${target_ref}")"; then
		decision="run-base-unavailable"
		detail="${target_ref}"
		printf '%s\n%s\n' "${decision}" "${detail}"
		return 0
	fi

	diff_output="$(git diff --name-only "${base_ref}" "${target_ref}" -- 2>/dev/null)" || diff_status=$?
	if [ "${diff_status}" -ne 0 ]; then
		decision="run-diff-failed"
		detail="${base_ref}..${target_ref}"
		printf '%s\n%s\n' "${decision}" "${detail}"
		return 0
	fi

	while IFS= read -r path; do
		[ -n "${path}" ] || continue
		if is_tf_candidate_path_for_project "${phase}" "${project_name}" "${path}"; then
			decision="run-diff-changed"
			detail="${path}"
			printf '%s\n%s\n' "${decision}" "${detail}"
			return 0
		fi
	done <<<"${diff_output}"

	status_output="$(git status --porcelain=v1 --untracked-files=all 2>/dev/null || true)"
	while IFS= read -r status_path; do
		[ -n "${status_path}" ] || continue
		status_path="${status_path#?? }"
		status_path="${status_path##* -> }"
		if is_tf_candidate_path_for_project "${phase}" "${project_name}" "${status_path}"; then
			decision="run-worktree-changed"
			detail="${status_path}"
			printf '%s\n%s\n' "${decision}" "${detail}"
			return 0
		fi
	done <<<"${status_output}"

	decision="skip-unchanged"
	printf '%s\n%s\n' "${decision}" "${detail}"
}

resolve_tf_change_base_ref() {
	local target_ref="${1:-HEAD}" target_commit="" base_commit=""

	target_commit="$(git rev-parse --verify "${target_ref}" 2>/dev/null)" || return 1

	if [ -n "${TF_CHANGE_BASE_REF}" ] && base_commit="$(git rev-parse --verify "${TF_CHANGE_BASE_REF}" 2>/dev/null)"; then
		if [ "${base_commit}" != "${target_commit}" ]; then
			printf '%s\n' "${TF_CHANGE_BASE_REF}"
			return 0
		fi
	fi

	if git rev-parse --verify "${target_ref}^1" >/dev/null 2>&1; then
		printf '%s^1\n' "${target_ref}"
		return 0
	fi
	return 1
}

run_tf_phases() {
	local phase=""

	for phase in "$@"; do
		[ -n "${phase}" ] || continue
		if ! run_requested_tf_phase "${phase}"; then
			return 1
		fi
	done
}

tofu_args_extract_subcommand() {
	local -a args=("$@")
	local i="" arg=""

	for ((i = 0; i < ${#args[@]}; i++)); do
		arg="${args[$i]}"
		case "${arg}" in
		-chdir)
			i=$((i + 1))
			;;
		-chdir=* | -help | --help | -version | --version) ;;
		-*) ;;
		*)
			printf '%s\n' "${arg}"
			return 0
			;;
		esac
	done

	return 1
}

tofu_args_have_explicit_vars() {
	local arg=""

	for arg in "$@"; do
		case "${arg}" in
		-var | -var=* | -var-file | -var-file=*)
			return 0
			;;
		esac
	done

	return 1
}

tofu_args_have_explicit_backend_config() {
	local arg=""

	for arg in "$@"; do
		case "${arg}" in
		-backend-config | -backend-config=*)
			return 0
			;;
		esac
	done

	return 1
}

tofu_subcommand_supports_var_files() {
	local subcommand="${1:-}"

	case "${subcommand}" in
	plan | apply | destroy | import | console)
		return 0
		;;
	*)
		return 1
		;;
	esac
}

resolve_tofu_auto_var_file_subcommand() {
	local subcommand=""

	if ! subcommand="$(tofu_args_extract_subcommand "$@")"; then
		return 1
	fi

	if ! tofu_subcommand_supports_var_files "${subcommand}"; then
		return 1
	fi

	if tofu_args_have_explicit_vars "$@"; then
		return 1
	fi

	printf '%s\n' "${subcommand}"
}

_exec_tofu_cmd() {
	local project_name="${1:-}"
	shift
	local subcommand="" discovered_tf_var_files=0
	local -a cmd=() tf_var_files=() pre_sub=() post_sub=()
	local found_sub=0 i="" arg=""

	if [ -n "${project_name}" ] && subcommand="$(resolve_tofu_auto_var_file_subcommand "$@")"; then
		materialize_tf_var_files_for_project "${project_name}" tf_var_files discovered_tf_var_files 1

		if [ "${discovered_tf_var_files}" -eq 0 ]; then
			echo "Sensitive tfvars: no *.tfvars.age files found under ${TF_SECRETS_DIR}" >&2
			if tf_project_requires_secret_tfvars "${project_name}"; then
				case "${subcommand}" in
				plan | apply | destroy)
					die "Refusing Terraform ${subcommand} for ${project_name}: no encrypted tfvars were discovered"
					;;
				esac
			fi
		fi

		# Insert var-file flags right after the subcommand so they precede any
		# positional args (tofu's Go flag parser stops at the first non-flag arg).
		for arg in "$@"; do
			if [ "${found_sub}" -eq 0 ] && [ "${arg}" = "${subcommand}" ]; then
				pre_sub+=("${arg}")
				found_sub=1
			elif [ "${found_sub}" -eq 0 ]; then
				pre_sub+=("${arg}")
			else
				post_sub+=("${arg}")
			fi
		done
		cmd=(tofu "${pre_sub[@]}")
		append_tf_var_files_to_cmd cmd "${tf_var_files[@]}"
		cmd+=("${post_sub[@]}")

		if [ "${#tf_var_files[@]}" -gt 0 ]; then
			echo "Terraform ${project_name}: appended ${#tf_var_files[@]} decrypted var-file(s) for ${subcommand}" >&2
		fi
	else
		cmd=(tofu "$@")
	fi

	run_with_combined_output "${cmd[@]}"
}

log_tf_action_context() {
	local tf_dir="$1" backend_kind="$2" backend_detail_1="$3" backend_detail_2="$4"

	echo "Working dir: ${tf_dir}" >&2

	case "${backend_kind}" in
	r2)
		echo "State bucket: ${R2_STATE_BUCKET}" >&2
		echo "State key: ${backend_detail_1}" >&2
		echo "Endpoint: ${backend_detail_2}" >&2
		;;
	gcs)
		echo "State bucket: ${GCP_STATE_BUCKET}" >&2
		echo "State prefix: ${backend_detail_1}" >&2
		if [ -n "${backend_detail_2}" ]; then
			echo "Backend impersonation: ${backend_detail_2}" >&2
		fi
		;;
	esac
}

run_tf_action() {
	local project_dir="$1" project_name="" provider_name=""
	local tf_dir="" plan_file="" backend_kind="" backend_detail_1="" backend_detail_2=""
	local -a init_cmd=()

	if ! {
		read -r tf_dir
		read -r project_name
		read -r provider_name
	} < <(resolve_tf_project_context "${project_dir}" 1); then
		return 1
	fi
	prepare_tf_project_runtime "${project_name}"

	if ! {
		read -r backend_kind
		read -r backend_detail_1
		read -r backend_detail_2
	} < <(resolve_tf_backend_context_for_project "${project_name}" "${provider_name}"); then
		return 1
	fi

	log_tf_action_context "${tf_dir}" "${backend_kind}" "${backend_detail_1}" "${backend_detail_2}"
	init_cmd=(tofu -chdir="${tf_dir}" init -lockfile=readonly)
	append_tf_backend_config_args_for_project init_cmd "${project_name}" "${provider_name}"
	if ! run_with_combined_output "${init_cmd[@]}"; then
		return 1
	fi

	if [ "${DRY_RUN}" -eq 1 ]; then
		if ! _exec_tofu_cmd "${project_name}" -chdir="${tf_dir}" plan -input=false; then
			return 1
		fi
		return
	fi

	ensure_tmp_dir
	plan_file="$(tmp_runtime_mktemp tf "tfplan.XXXXXX")"
	if ! _exec_tofu_cmd "${project_name}" -chdir="${tf_dir}" plan -input=false -out="${plan_file}"; then
		return 1
	fi
	# Apply saved plan (no var-file injection)
	if ! _exec_tofu_cmd "" -chdir="${tf_dir}" apply -input=false -auto-approve "${plan_file}"; then
		return 1
	fi
}

log_tf_project_status() {
	local project_name="$1" status="$2"

	echo "Terraform ${project_name}: ${status}" >&2
}

run_tf_project_action() {
	local phase="$1" project_name="$2" project_dir="$3" log_file="" status_file="" rc=0

	log_grouped_nested_item_start "$(log_group_tf_project_title "${phase}" "${project_name}")"
	log_subsection "Terraform Project: ${project_name}"
	ensure_tmp_dir
	keep_diag_on_failure
	log_file="$(phase_item_log_file "${NIXBOT_DIAG_DIR}" "tf" "${phase}" "${project_name}")"
	status_file="$(phase_item_status_file "${NIXBOT_DIAG_DIR}" "tf" "${phase}" "${project_name}")"
	if run_tf_action "${project_dir}" > >(tee -a "${log_file}") 2>&1; then
		write_status_file "${status_file}" 0
	else
		rc="$?"
		write_status_file "${status_file}" "${rc}"
	fi
	log_grouped_item_end
	[ "${rc}" -eq 0 ]
}

run_requested_tf_project_by_name() {
	local phase="$1" project_name="$2" project_dir="$3" action_need="" action_detail=""

	if ! {
		read -r action_need
		read -r action_detail
	} < <(evaluate_tf_project_action_need "${phase}" "${project_name}"); then
		return 1
	fi

	case "${action_need}" in
	run-force)
		echo "Terraform change detection bypassed by --force" >&2
		;;
	run-target-unavailable)
		echo "Terraform change detection unavailable for ${action_detail}; running TF ${phase}" >&2
		;;
	run-base-unavailable)
		echo "Terraform change base unavailable for ${action_detail}; running TF ${phase}" >&2
		;;
	run-diff-failed)
		echo "Terraform change detection failed for ${action_detail}; running TF ${phase}" >&2
		;;
	run-diff-changed)
		echo "Terraform ${project_name} change detected: ${action_detail}" >&2
		;;
	run-worktree-changed)
		echo "Terraform ${project_name} working tree change detected: ${action_detail}" >&2
		;;
	skip-unchanged)
		echo "Terraform ${project_name} unchanged; skipping TF action" >&2
		log_tf_project_status "${project_name}" "skip"
		record_tf_run_summary "${phase}" "${project_name}" "skip"
		return 0
		;;
	*)
		die "Unsupported Terraform action evaluation for ${project_name}: ${action_need}"
		;;
	esac

	if run_tf_project_action "${phase}" "${project_name}" "${project_dir}"; then
		log_tf_project_status "${project_name}" "ok"
		record_tf_run_summary "${phase}" "${project_name}" "ok"
		return 0
	fi

	log_tf_project_status "${project_name}" "fail"
	record_tf_run_summary "${phase}" "${project_name}" "fail"
	return 1
}

tofu_wrapper_extract_chdir() {
	local -a args=("$@")
	local i="" arg=""

	for ((i = 0; i < ${#args[@]}; i++)); do
		arg="${args[$i]}"
		case "${arg}" in
		-chdir=*)
			printf '%s\n' "${arg#-chdir=}"
			return 0
			;;
		-chdir)
			if [ $((i + 1)) -lt ${#args[@]} ]; then
				printf '%s\n' "${args[$((i + 1))]}"
				return 0
			fi
			;;
		esac
	done

	return 1
}

resolve_tofu_wrapper_context() {
	local chdir_arg="" input_dir=""

	chdir_arg="$(tofu_wrapper_extract_chdir "$@" || true)"
	input_dir="${chdir_arg:-$(pwd -P)}"
	resolve_tf_project_context "${input_dir}" 0
}

run_tofu_wrapper() {
	local -a tofu_args=("$@")
	local project_dir="" project_name="" provider_name="" subcommand=""
	local -a cmd=()

	[ "${#tofu_args[@]}" -gt 0 ] || die "Usage: nixbot tofu <tofu-args...>"
	[ -z "${SSH_ORIGINAL_COMMAND:-}" ] || die "The nixbot tofu wrapper is local-only and cannot run via SSH forced-command/ci trigger."

	if {
		read -r project_dir
		read -r project_name
		read -r provider_name
	} < <(resolve_tofu_wrapper_context "${tofu_args[@]}") && [ -n "${project_name}" ]; then
		prepare_tf_project_runtime "${project_name}"
		echo "Terraform wrapper project: ${project_name} (${provider_name})" >&2
	fi

	subcommand="$(tofu_args_extract_subcommand "${tofu_args[@]}" || true)"
	if [ -n "${project_name}" ] && [ "${subcommand}" = "init" ] && ! tofu_args_have_explicit_backend_config "${tofu_args[@]}"; then
		cmd=(tofu "${tofu_args[@]}")
		append_tf_backend_config_args_for_project cmd "${project_name}" "${provider_name}" ||
			die "Unsupported Terraform backend for wrapper init: ${project_name}"
		run_with_combined_output "${cmd[@]}"
		return
	fi

	_exec_tofu_cmd "${project_name}" "${tofu_args[@]}"
}

run_requested_tf_phase() {
	local phase="$1" project_dir="" found=0 project_name="" project_rc=0 phase_project_dirs=""

	log_section "Phase: Terraform (${phase})"

	if ! phase_project_dirs="$(tf_project_dirs_for_phase "${phase}")"; then
		return 1
	fi

	if [ -n "${phase_project_dirs}" ]; then
		while IFS= read -r project_dir; do
			[ -n "${project_dir}" ] || continue
			found=1
			project_name="$(tf_project_name_from_dir "${project_dir}")"
			project_rc=0

			run_requested_tf_project_by_name "${phase}" "${project_name}" "${project_dir}" || project_rc=1

			if [ "${project_rc}" -ne 0 ]; then
				return 1
			fi
		done <<<"${phase_project_dirs}"
	fi

	if [ "${found}" -eq 0 ]; then
		echo "No Terraform ${phase} projects found; skipping" >&2
	fi
}

run_requested_tf_project() {
	local action="$1" project_name="" phase="" project_dir=""

	project_name="$(tf_action_project_name "${action}")" || die "Unsupported Terraform project action: ${action}"
	tf_project_name_is_configured "${project_name}" || die "Unsupported Terraform project action: ${action}"
	phase="$(tf_project_phase_from_name "${project_name}")" || die "Unable to determine Terraform phase for project: ${project_name}"
	project_dir="$(tf_project_dir_from_name "${project_name}")"
	[ -d "${project_dir}" ] || die "Configured Terraform project directory not found: ${project_dir}"

	log_section "Phase: Terraform (${phase})"
	run_requested_tf_project_by_name "${phase}" "${project_name}" "${project_dir}"
}

run_tf_only_action() {
	case "${ACTION}" in
	tf)
		run_tf_phases dns platform apps
		;;
	tf-dns)
		run_tf_phases dns
		;;
	tf-platform)
		run_tf_phases platform
		;;
	tf-apps)
		run_tf_phases apps
		;;
	tf/*)
		run_requested_tf_project "${ACTION}"
		;;
	*)
		die "Unsupported Terraform-only action: ${ACTION}"
		;;
	esac
}

##### Logging #####

log_heading() {
	local level="$1" title="$2" group_mode="${3:-auto}"

	case "${level}" in
	section)
		if is_github_actions_log_mode; then
			log_group_end
			if log_group_should_section "${title}" "${group_mode}"; then
				log_group_start "${title}"
			fi
		fi
		printf '\n========== %s ==========\n' "${title}" >&2
		;;
	subsection)
		printf -- '--- %s ---\n' "${title}" >&2
		;;
	*)
		die "Unsupported log heading level: ${level}"
		;;
	esac
}

log_section() {
	local title="$1" group_mode="${2:-auto}"

	log_heading section "${title}" "${group_mode}"
}

log_group_start() {
	local title="$1"

	printf '::group::%s\n' "${title}" >&2
	_NIXBOT_LOG_GROUP_DEPTH=$((_NIXBOT_LOG_GROUP_DEPTH + 1))
}

log_group_end() {
	if is_github_actions_log_mode && [ "${_NIXBOT_LOG_GROUP_DEPTH:-0}" -gt 0 ]; then
		printf '::endgroup::\n' >&2
		_NIXBOT_LOG_GROUP_DEPTH=$((_NIXBOT_LOG_GROUP_DEPTH - 1))
	fi
}

log_group_end_all() {
	while is_github_actions_log_mode && [ "${_NIXBOT_LOG_GROUP_DEPTH:-0}" -gt 0 ]; do
		log_group_end
	done
}

log_group_should_section() {
	local title="$1" group_mode="${2:-auto}"

	case "${group_mode}" in
	none)
		return 1
		;;
	esac

	case "${title}" in
	"Phase: Build" | "Phase: Snapshot" | "Phase: Acquire" | "Phase: Deploy" | "Phase: Health Check" | "Phase: Rollback" | "Phase: Bootstrap Key Check")
		return 0
		;;
	"Phase: Terraform ("*)
		return 0
		;;
	*)
		return 1
		;;
	esac
}

log_subsection() {
	local title="$1"

	log_heading subsection "${title}"
}

log_grouped_item_start() {
	local group_title="$1"

	if is_github_actions_log_mode; then
		log_group_end
		log_group_start "${group_title}"
	fi
}

log_grouped_nested_item_start() {
	local group_title="$1"

	if is_github_actions_log_mode; then
		log_group_start "${group_title}"
	fi
}

log_grouped_item_end() {
	if is_github_actions_log_mode; then
		log_group_end
	fi
}

log_group_tf_project_title() {
	local phase="$1" project_name="$2"

	printf 'Phase: Terraform (%s) / %s\n' "${phase}" "${project_name}"
}

log_host_stage() {
	local phase="$1" node="$2" extra="${3:-}"
	local colored_node="" colored_phase=""

	if log_group_scope_matches "${phase}"; then
		log_grouped_item_start "$(log_group_host_stage_title "${phase}" "${node}")"
	fi

	_NIXBOT_HOST_LOG_PHASE="${phase}"
	colored_node="$(colorize "$(host_color_code "${node}" "${phase}")" "${node}")"
	colored_phase="$(colorize "${_NIXBOT_C_GRAY}" "${phase}")"
	printf '\n-------- %s | %s --------\n' "${colored_node}" "${colored_phase}" >&2
	if [ -n "${extra}" ]; then
		printf '[%s] %s | %s\n' "${colored_node}" "${colored_phase}" "${extra}" >&2
	else
		printf '[%s] %s\n' "${colored_node}" "${colored_phase}" >&2
	fi
}

log_group_scope_start() {
	_NIXBOT_LOG_GROUP_SCOPE="$1"
}

log_group_scope_end() {
	_NIXBOT_LOG_GROUP_SCOPE=""
}

log_grouped_phase_section() {
	local title="$1" scope="$2" grouped="$3"

	if [ "${grouped}" -eq 1 ]; then
		log_group_scope_start "${scope}"
		log_section "${title}" none
	else
		log_group_scope_end
		log_section "${title}"
	fi
}

log_group_scope_matches() {
	local scope="$1"

	is_github_actions_log_mode || return 1
	[ -n "${_NIXBOT_LOG_GROUP_SCOPE:-}" ] || return 1
	[ "${_NIXBOT_LOG_GROUP_SCOPE}" = "${scope}" ]
}

log_group_end_host_stage() {
	local phase="$1"

	if log_group_scope_matches "${phase}"; then
		log_grouped_item_end
	fi
}

log_group_host_stage_title() {
	local phase="$1" node="$2" phase_title=""

	case "${phase}" in
	build)
		phase_title="Build"
		;;
	acquire)
		phase_title="Acquire"
		;;
	deploy)
		phase_title="Deploy"
		;;
	snapshot)
		phase_title="Snapshot"
		;;
	rollback)
		phase_title="Rollback"
		;;
	bootstrap-check)
		phase_title="Bootstrap Key Check"
		;;
	*)
		phase_title="${phase}"
		;;
	esac

	printf 'Phase: %s / %s\n' "${phase_title}" "${node}"
}

join_by_comma() {
	local first=1 item

	for item in "$@"; do
		[ -n "${item}" ] || continue
		if [ "${first}" -eq 1 ]; then
			printf '%s' "${item}"
			first=0
		else
			printf ', %s' "${item}"
		fi
	done

	if [ "${first}" -eq 1 ]; then
		printf '(none)'
	fi
}

print_host_block() {
	local title="$1"
	shift
	local item=""

	echo "${title}:" >&2
	if [ "$#" -eq 0 ]; then
		echo "  - (none)" >&2
		return
	fi

	for item in "$@"; do
		[ -n "${item}" ] || continue
		echo "  - ${item}" >&2
	done
}

prefix_host_logs_with_prefix() {
	local prefix_str="$1"

	awk -v prefix="${prefix_str}" '{ if (length($0) == 0) { print ""; } else { print prefix $0; } fflush(); }'
}

should_format_host_console_logs() {
	case "${LOG_FORMAT:-auto}" in
	gh | github-actions)
		return 1
		;;
	auto)
		[ "${GITHUB_ACTIONS:-false}" = "true" ] && return 1
		;;
	esac
	return 0
}

format_host_console_logs() {
	local red="" yellow="" green="" reset=""

	if ! should_format_host_console_logs; then
		cat
		return 0
	fi

	if should_use_color; then
		red="${_NIXBOT_C_RED}"
		yellow="${_NIXBOT_C_YELLOW}"
		green="${_NIXBOT_C_GREEN}"
		reset="${_NIXBOT_C_RESET}"
	fi

	awk \
		-v red="${red}" \
		-v yellow="${yellow}" \
		-v green="${green}" \
		-v reset="${reset}" '
	function quote_value(value) {
		gsub(/"/, "\\\"", value)
		return "\"" value "\""
	}

	function store_basename(path, parts, count) {
		count = split(path, parts, "/")
		return parts[count]
	}

	function quoted_field(line, field_index, fields, count) {
		count = split(line, fields, "'\''")
		if (count >= field_index) {
			return fields[field_index]
		}
		return ""
	}

	function list_count(list, items) {
		if (list == "") {
			return 0
		}
		return split(list, items, /, */)
	}

	function color_for(line) {
		if (red != "" && line ~ /(^|[[:space:]])(FAILED|Failed|failed)([[:space:]:;.,'\''")]|$)|\[prefetch-ai-model\].*failed=[1-9][0-9]*|state=failed\/|result=failed|Active: failed|status=[0-9]+\/FAILURE|unhealthy|Health check failed|health check failed|Deploy failed|deploy failed|Rollback failed|rollback failed|Failed with result|failed with result|warning: .*failed|× /) {
			return red
		}
		if (yellow != "" && line ~ /warning:|pending\/failed|still settling|system_jobs=[1-9][0-9]*|result=exit-code|auto-restart|restart-queued|start-limit|transport (closed|unavailable)|Connection timed out|heartbeat probe failed|\(starting\)/) {
			return yellow
		}
		if (green != "" && line ~ /\[health-check\] ok/) {
			return green
		}
		return ""
	}

	function format_unit_action(action, list, user, count, out) {
		count = list_count(list)
		out = "[user-units]"
		if (user != "") {
			out = out " user=" user
		}
		return out " action=" action " count=" count " units=" quote_value(list)
	}

	function emit(line, color) {
		if (color == "plain") {
			color = ""
		} else if (color == "") {
			color = color_for(line)
		}
		if (color != "") {
			print color line reset
		} else {
			print line
		}
		fflush()
	}

	function format_unit_row(line, tag, scope, user, include_desc, fields, count, desc, idx, out) {
		count = split(line, fields, /[[:space:]]+/)
		if (count < 4 || (fields[1] !~ /\.(service|target)$/ && !(scope == "ignored-failed-system" && fields[3] == "failed"))) {
			return ""
		}
		if (include_desc == "") {
			include_desc = 1
		}
		desc = ""
		for (idx = 5; idx <= count; idx++) {
			desc = desc (desc == "" ? "" : " ") fields[idx]
		}
		if (fields[1] ~ /^[0-9a-f]+-[0-9a-f]+\.service$/ && desc ~ /healthcheck run /) {
			fields[1] = "podman-healthcheck:" substr(fields[1], 1, 12)
		}
		if (scope == "user") {
			out = tag " user=" user " unit=" fields[1] " load=" fields[2] " state=" fields[3] "/" fields[4]
		} else {
			out = tag " " scope " unit=" fields[1] " load=" fields[2] " state=" fields[3] "/" fields[4]
		}
		if (include_desc && desc != "") {
			out = out " desc=" quote_value(desc)
		}
		return out
	}

	function format_job_row(line, fields, count) {
		count = split(line, fields, /[[:space:]]+/)
		if (count < 4 || fields[1] !~ /^[0-9]+$/) {
			return ""
		}
		return "[activation] system_job id=" fields[1] " unit=" fields[2] " type=" fields[3] " state=" fields[4]
	}

	{
		line = $0
		if (line ~ /^copying 0 paths\.\.\.$/) {
			emit("[copy] closure already present", "")
			next
		}
		if (match(line, /^copying [0-9]+ paths\.\.\.$/)) {
			count = line
			sub(/^copying /, "", count)
			sub(/ paths\.\.\.$/, "", count)
			emit("[copy] copying " count " store paths", "")
			next
		}
		if (line ~ /^building '\''\/nix\/store\/.*\.drv'\''\.\.\.$/) {
			path = quoted_field(line, 2)
			emit("[build] " store_basename(path), "")
			next
		}
		if (line ~ /^Copying built closure to [^:]+: \/nix\/store\//) {
			path = line
			sub(/^Copying built closure to [^:]+: /, "", path)
			emit("[copy] built closure " store_basename(path), "")
			next
		}
		if (line ~ /^copying path '\''\/nix\/store\//) {
			path = quoted_field(line, 2)
			emit("[copy] " store_basename(path), "")
			next
		}
		if (line ~ /^\/nix\/store\//) {
			emit("[store] " store_basename(line), "")
			next
		}
		if (line ~ /^\[pre-activation\] pulling declared Podman Compose images from \/nix\/store\//) {
			emit("[prefetch-podman-image] start", "")
			next
		}
		if (line == "Checking switch inhibitors... done") {
			emit("[switch] inhibitors ok", "")
			next
		}
		if (line == "activating the configuration...") {
			emit("[switch] activating configuration", "")
			next
		}
		if (line == "setting up /etc...") {
			emit("[switch] updating /etc", "")
			next
		}
		if (match(line, /^\[agenix\] creating new generation in \/run\/agenix\.d\/[0-9]+$/)) {
			generation = line
			sub(/^.*\/run\/agenix\.d\//, "", generation)
			emit("[agenix] creating generation=" generation, "")
			next
		}
		if (line == "[agenix] decrypting secrets...") {
			emit("[agenix] decrypting secrets", "")
			next
		}
		if (line ~ /^decrypting '\''.*'\'' to '\''\/run\/agenix\.d\/[0-9]+\//) {
			target = quoted_field(line, 4)
			emit("[agenix] decrypted " store_basename(target), "")
			next
		}
		if (match(line, /^\[agenix\] symlinking new secrets to \/run\/agenix \(generation [0-9]+\)\.\.\.$/)) {
			generation = line
			sub(/^.*\(generation /, "", generation)
			sub(/\)\.\.\.$/, "", generation)
			emit("[agenix] generation=" generation " active", "")
			next
		}
		if (match(line, /^\[agenix\] removing old secrets \(generation [0-9]+\)\.\.\.$/)) {
			generation = line
			sub(/^.*\(generation /, "", generation)
			sub(/\)\.\.\.$/, "", generation)
			emit("[agenix] removed generation=" generation, "")
			next
		}
		if (line == "[agenix] chowning...") {
			emit("[agenix] fixing ownership", "")
			next
		}
		if (match(line, /^reloading user units for [^ ]+\.\.\.$/)) {
			current_user = line
			sub(/^reloading user units for /, "", current_user)
			sub(/\.\.\.$/, "", current_user)
			emit("[user-units] user=" current_user " reload", "")
			next
		}
		if (match(line, /^(reloading|restarting|starting|stopping) the following user units: /)) {
			action = line
			sub(/ the following user units: .*$/, "", action)
			units = line
			sub(/^[^:]+: /, "", units)
			emit(format_unit_action(action, units, current_user), "")
			next
		}
		if (match(line, /^(reloading|restarting|starting|stopping) the following units: /)) {
			action = line
			sub(/ the following units: .*$/, "", action)
			units = line
			sub(/^[^:]+: /, "", units)
			emit("[system-units] action=" action " count=" list_count(units) " units=" quote_value(units), "")
			next
		}
		if (match(line, /^restarting [-A-Za-z0-9_.@]+$/)) {
			unit = line
			sub(/^restarting /, "", unit)
			emit("[system-units] action=restart count=1 units=" quote_value(unit), "")
			next
		}
		if (match(line, /^\[pre-switch\] preserving failed user units for [^ ]+ for post-switch reconciliation:$/)) {
			context = "pre-switch-user"
			context_user = line
			sub(/^\[pre-switch\] preserving failed user units for /, "", context_user)
			sub(/ for post-switch reconciliation:$/, "", context_user)
			emit("[pre-switch] user=" context_user " preserving failed units for post-switch reconciliation:", yellow)
			next
		}
		if (line ~ /^\[activation\] /) {
			context = ""
			context_user = ""
			if (line ~ /: no active systemd jobs; waiting for activation process or remote systemd-run timeout$/) {
				emit("[activation] system_jobs=0 wait=" quote_value("activation process or remote systemd-run timeout"), "")
				next
			}
			if (line ~ /: active systemd jobs:$/) {
				context = "jobs"
				emit("[activation] active systemd jobs:", yellow)
				next
			}
			if (line ~ /: failed system units:$/) {
				context = "failed-system"
				emit("[activation] failed system units:", red)
				next
			}
			if (match(line, /: pending user units for [^:]+:$/)) {
				context = "user"
				context_user = line
				sub(/^.*: pending user units for /, "", context_user)
				sub(/:$/, "", context_user)
				emit("[activation] user=" context_user " pending units:", yellow)
				next
			}
			if (match(line, /: pending\/failed user units for [^:]+:$/)) {
				context = "user"
				context_user = line
				sub(/^.*: pending\/failed user units for /, "", context_user)
				sub(/:$/, "", context_user)
				emit("[activation] user=" context_user " pending/failed units:", yellow)
				next
			}
			display_line = line
			sub(/^\[activation\] [^:]+: /, "[activation] ", display_line)
			emit(display_line, "")
			next
		}
		if (line ~ /^\[health-check\] /) {
			context = ""
			context_user = ""
			if (line ~ /^\[health-check\] warning: advisory /) {
				emit(line, yellow)
				next
			}
			if (line ~ /^\[health-check\] ignored by rollout policy:/) {
				emit(line, "plain")
				next
			}
			if (line == "[health-check] failed system units ignored by host policy:") {
				context = "health-ignored-system"
				emit(line, "plain")
				next
			}
			if (match(line, /^\[health-check\] transient Podman healthcheck units observed for user [^;]+;/)) {
				context = "health-transient-user"
				context_user = line
				sub(/^\[health-check\] transient Podman healthcheck units observed for user /, "", context_user)
				sub(/;.*/, "", context_user)
				emit("[health-check] user=" context_user " transient Podman healthcheck units observed; checking current container health:", yellow)
				next
			}
			if (match(line, /^\[health-check\] FAILED units for user [^:]+:$/)) {
				context = "health-failed-user"
				context_user = line
				sub(/^\[health-check\] FAILED units for user /, "", context_user)
				sub(/:$/, "", context_user)
				emit("[health-check] user=" context_user " failed units:", red)
				next
			}
			if (line ~ /^\[health-check\] FAILED system units:$/) {
				context = "health-failed-system"
				context_user = ""
				emit("[health-check] failed system units:", red)
				next
			}
			emit(line, "")
			next
		}
		if (line ~ /^\[user [^]]+ units still settling\]$/) {
			context = "health-user"
			context_user = line
			sub(/^\[user /, "", context_user)
			sub(/ units still settling\]$/, "", context_user)
			emit("[health-check] user=" context_user " units still settling:", yellow)
			next
		}
		if (line ~ /^\[system units still settling\]$/) {
			context = "health-system"
			context_user = ""
			emit("[health-check] system units still settling:", yellow)
			next
		}
		if (line ~ /^\[system\]$/) {
			context = "health-podman-system"
			context_user = ""
			emit("[health-check] system Podman containers:", yellow)
			next
		}
		if (line ~ /^\[user [^]]+ rootless podman mutations\]$/) {
			context = "health-rootless-mutation-user"
			context_user = line
			sub(/^\[user /, "", context_user)
			sub(/ rootless podman mutations\]$/, "", context_user)
			emit("[health-check] user=" context_user " rootless Podman mutations:", yellow)
			next
		}
		if (line ~ /^\[user [^]]+\]$/) {
			context = "health-podman-user"
			context_user = line
			sub(/^\[user /, "", context_user)
			sub(/\]$/, "", context_user)
			emit("[health-check] user=" context_user " Podman containers:", yellow)
			next
		}
		if (context == "user") {
			formatted = format_unit_row(line, "[activation]", "user", context_user, 0)
			if (formatted != "") {
				emit(formatted, "")
				next
			}
		} else if (context == "pre-switch-user") {
			formatted = format_unit_row(line, "[pre-switch]", "user", context_user, 0)
			if (formatted != "") {
				emit(formatted, "")
				next
			}
		} else if (context == "failed-system") {
			formatted = format_unit_row(line, "[activation]", "failed-system", "")
			if (formatted != "") {
				emit(formatted, red)
				next
			}
		} else if (context == "jobs") {
			formatted = format_job_row(line)
			if (formatted != "") {
				emit(formatted, yellow)
				next
			}
		} else if (context == "health-user") {
			formatted = format_unit_row(line, "[health-check]", "user", context_user, 0)
			if (formatted != "") {
				emit(formatted, "")
				next
			}
		} else if (context == "health-system") {
			formatted = format_unit_row(line, "[health-check]", "system", "", 0)
			if (formatted != "") {
				emit(formatted, "")
				next
			}
		} else if (context == "health-transient-user") {
			formatted = format_unit_row(line, "[health-check]", "transient-podman-healthcheck", context_user, 0)
			if (formatted != "") {
				emit(formatted, yellow)
				next
			}
		} else if (context == "health-failed-user") {
			formatted = format_unit_row(line, "[health-check]", "user", context_user, 0)
			if (formatted != "") {
				emit(formatted, red)
				next
			}
		} else if (context == "health-failed-system") {
			formatted = format_unit_row(line, "[health-check]", "failed-system", "", 0)
			if (formatted != "") {
				emit(formatted, red)
				next
			}
		} else if (context == "health-ignored-system") {
			formatted = format_unit_row(line, "[health-check]", "ignored-failed-system", "", 0)
			if (formatted != "") {
				emit(formatted, "plain")
				next
			}
		} else if (context == "health-podman-user" || context == "health-podman-system") {
			if (match(line, /^(starting|unhealthy) [^[:space:]]+ /)) {
				health = line
				sub(/ .*/, "", health)
				container = line
				sub(/^(starting|unhealthy) /, "", container)
				sub(/ .*/, "", container)
				status = line
				sub(/^(starting|unhealthy) [^[:space:]]+ /, "", status)
				if (context == "health-podman-user") {
					emit("[health-check] user=" context_user " container=" container " health=" health " status=" quote_value(status), "")
				} else {
					emit("[health-check] system container=" container " health=" health " status=" quote_value(status), "")
				}
				next
			}
		} else if (context == "health-rootless-mutation-user") {
			if (match(line, /^rootless-mutation [^[:space:]]+ /)) {
				service = line
				sub(/^rootless-mutation /, "", service)
				sub(/ .*/, "", service)
				details = line
				sub(/^rootless-mutation [^[:space:]]+ /, "", details)
				emit("[health-check] user=" context_user " rootless-mutation service=" service " " details, yellow)
				next
			}
		}
		emit(line, "")
	}'
}

prefix_host_logs() {
	local node="$1" phase="${2:-${_NIXBOT_HOST_LOG_PHASE:-}}"
	local color="" reset=""

	if should_use_color; then
		color="$(host_color_code "${node}" "${phase}")"
		reset="${_NIXBOT_C_RESET}"
	fi
	prefix_host_logs_with_prefix "| ${color}${node}${reset} | "
}

prefix_host_logs_plain() {
	prefix_host_logs_with_prefix "| $1 | "
}

host_log_prefix_enabled() {
	[ "${FORCE_PREFIX_HOST_LOGS}" -eq 1 ] && ! host_log_prefix_active
}

tee_prefixed_host_logs() {
	local node="$1" log_file="$2" phase="${3:-${_NIXBOT_HOST_LOG_PHASE:-}}"

	if should_use_color; then
		tee >(strip_ansi_escape_sequences | prefix_host_logs_plain "${node}" >>"${log_file}") |
			format_host_console_logs "${node}" "${phase}" |
			prefix_host_logs "${node}" "${phase}"
	else
		tee >(strip_ansi_escape_sequences | prefix_host_logs_plain "${node}" >>"${log_file}") |
			format_host_console_logs "${node}" "${phase}" |
			prefix_host_logs_plain "${node}"
	fi
}

tee_plain_host_logs() {
	local log_file="$1"

	tee >(strip_ansi_escape_sequences >>"${log_file}")
}

host_log_prefix_active() {
	[ "${_NIXBOT_HOST_LOG_PREFIX_ACTIVE:-0}" -eq 1 ]
}

run_with_host_log_prefix_context() {
	local phase="$1"
	shift
	local previous_active="${_NIXBOT_HOST_LOG_PREFIX_ACTIVE:-0}"
	local previous_phase="${_NIXBOT_HOST_LOG_PHASE:-}" rc=0 shell_opts="$-"

	case "${shell_opts}" in
	*e*)
		set +e
		;;
	esac
	_NIXBOT_HOST_LOG_PREFIX_ACTIVE=1
	_NIXBOT_HOST_LOG_PHASE="${phase}"
	"$@"
	rc="$?"
	_NIXBOT_HOST_LOG_PREFIX_ACTIVE="${previous_active}"
	_NIXBOT_HOST_LOG_PHASE="${previous_phase}"
	case "${shell_opts}" in
	*e*)
		set -e
		;;
	esac
	return "${rc}"
}

record_advisory_health_warnings() {
	# One event per host/scope/unit/state across health polls and transport retries.
	LC_ALL=C awk -v file="$1" '
		function exact_service(field) {
			if (!sub(/^unit=/, "", field) || length(field) > 255) return 0
			gsub(/\\x[[:xdigit:]]{2}/, "_", field)
			return field ~ /^[A-Za-z0-9_:-][A-Za-z0-9_.:-]*(@[A-Za-z0-9_.:-]+)?\.service$/
		}
		/^\[health-check\] warning: advisory / && NF == 6 &&
			($4 == "scope=system" || ($4 ~ /^user=[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$/ && $4 !~ /^user=[0-9]+$/)) &&
			exact_service($5) &&
			$6 ~ /^state=(failed|activating|deactivating|reloading)\r?$/ {
			sub(/\r$/, "")
			event = $4 " " $5 " " $6
			if (seen[event]++) next
			if (file != "") print event > file
		}
		{ print; fflush() }
	'
}

host_log_filter() {
	local node="$1" phase="${2:-${_NIXBOT_HOST_LOG_PHASE:-}}"

	if host_log_prefix_enabled; then
		format_host_console_logs "${node}" "${phase}" | prefix_host_logs "${node}" "${phase}"
	else
		cat
	fi
}

tee_host_log_filter() {
	local node="$1" log_file="$2" phase="${3:-${_NIXBOT_HOST_LOG_PHASE:-}}"

	if host_log_prefix_enabled; then
		tee_prefixed_host_logs "${node}" "${log_file}" "${phase}"
	else
		tee_plain_host_logs "${log_file}"
	fi
}

append_host_log_filter() {
	local node="$1" log_file="$2"

	if host_log_prefix_enabled; then
		prefix_host_logs_plain "${node}" >>"${log_file}"
	else
		strip_ansi_escape_sequences >>"${log_file}"
	fi
}

strip_ansi_escape_sequences() {
	LC_ALL=C sed -E $'s|\x1B\\[[0-?]*[ -/]*[@-~]||g'
}

run_with_combined_output() {
	(
		exec 2>&1
		"$@"
	)
}

array_contains() {
	local needle="$1"
	shift
	local item=""

	for item in "$@"; do
		[ "${item}" = "${needle}" ] && return 0
	done

	return 1
}

host_final_status() {
	local action="$1" node="$2"
	local fully_skipped_hosts_name="$3" build_ok_hosts_name="$4" build_failed_hosts_name="$5"
	local snapshot_failed_hosts_name="$6" deploy_ok_hosts_name="$7"
	local deploy_skipped_hosts_name="$8" deploy_failed_hosts_name="$9"
	local optional_snapshot_skipped_hosts_name="${10}" optional_rollback_ok_hosts_name="${11}"
	local optional_rollback_failed_hosts_name="${12}"
	local rollback_ok_hosts_name="${13}" rollback_failed_hosts_name="${14}"
	local deploy_failed_rollback_ok_hosts_name="${15}"
	local deploy_failed_rollback_failed_hosts_name="${16}"
	local health_failed_hosts_name="${17}" health_failed_rollback_ok_hosts_name="${18}"
	local health_failed_rollback_failed_hosts_name="${19}"
	local -n hfs_fully_skipped_hosts_in_ref="${fully_skipped_hosts_name}"
	local -n hfs_build_ok_hosts_in_ref="${build_ok_hosts_name}"
	local -n hfs_build_failed_hosts_in_ref="${build_failed_hosts_name}"
	# shellcheck disable=SC2178
	local -n hfs_snapshot_failed_hosts_in_ref="${snapshot_failed_hosts_name}"
	local -n hfs_deploy_ok_hosts_in_ref="${deploy_ok_hosts_name}"
	local -n hfs_deploy_skipped_hosts_in_ref="${deploy_skipped_hosts_name}"
	# shellcheck disable=SC2178
	local -n hfs_deploy_failed_hosts_in_ref="${deploy_failed_hosts_name}"
	local -n hfs_optional_snapshot_skipped_hosts_in_ref="${optional_snapshot_skipped_hosts_name}"
	local -n hfs_optional_rollback_ok_hosts_in_ref="${optional_rollback_ok_hosts_name}"
	local -n hfs_optional_rollback_failed_hosts_in_ref="${optional_rollback_failed_hosts_name}"
	local -n hfs_rollback_ok_hosts_in_ref="${rollback_ok_hosts_name}"
	local -n hfs_rollback_failed_hosts_in_ref="${rollback_failed_hosts_name}"
	local -n hfs_deploy_failed_rollback_ok_hosts_in_ref="${deploy_failed_rollback_ok_hosts_name}"
	local -n hfs_deploy_failed_rollback_failed_hosts_in_ref="${deploy_failed_rollback_failed_hosts_name}"
	local -n hfs_health_failed_hosts_in_ref="${health_failed_hosts_name}"
	local -n hfs_health_failed_rollback_ok_hosts_in_ref="${health_failed_rollback_ok_hosts_name}"
	local -n hfs_health_failed_rollback_failed_hosts_in_ref="${health_failed_rollback_failed_hosts_name}"

	if array_contains "${node}" "${hfs_build_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (build)'
		return
	fi

	if array_contains "${node}" "${hfs_fully_skipped_hosts_in_ref[@]}"; then
		printf '%s' 'skip'
		return
	fi

	if [ "${action}" = "build" ] || [ "${action}" = "check-bootstrap" ]; then
		if array_contains "${node}" "${hfs_build_ok_hosts_in_ref[@]}"; then
			printf '%s' 'ok'
		else
			printf '%s' 'FAIL'
		fi
		return
	fi

	if array_contains "${node}" "${hfs_optional_rollback_failed_hosts_in_ref[@]}"; then
		printf '%s' 'optional (rollback failed)'
	elif array_contains "${node}" "${hfs_optional_snapshot_skipped_hosts_in_ref[@]}"; then
		printf '%s' 'optional (snapshot skipped)'
	elif array_contains "${node}" "${hfs_optional_rollback_ok_hosts_in_ref[@]}"; then
		printf '%s' 'optional (rolled back)'
	elif array_contains "${node}" "${hfs_rollback_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (rollback)'
	elif array_contains "${node}" "${hfs_health_failed_rollback_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (health; rollback failed)'
	elif array_contains "${node}" "${hfs_health_failed_rollback_ok_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (health; rolled back)'
	elif array_contains "${node}" "${hfs_health_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (health)'
	elif array_contains "${node}" "${hfs_deploy_failed_rollback_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (deploy; rollback failed)'
	elif array_contains "${node}" "${hfs_snapshot_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (snapshot)'
	elif array_contains "${node}" "${hfs_deploy_failed_rollback_ok_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (deploy; rolled back)'
	elif array_contains "${node}" "${hfs_deploy_failed_hosts_in_ref[@]}"; then
		printf '%s' 'FAIL (deploy)'
	elif array_contains "${node}" "${hfs_rollback_ok_hosts_in_ref[@]}"; then
		printf '%s' 'rolled back'
	elif array_contains "${node}" "${hfs_deploy_skipped_hosts_in_ref[@]}"; then
		printf '%s' 'ok (skip)'
	elif array_contains "${node}" "${hfs_deploy_ok_hosts_in_ref[@]}"; then
		printf '%s' 'ok'
	elif array_contains "${node}" "${hfs_build_ok_hosts_in_ref[@]}"; then
		printf '%s' 'built'
	else
		printf '%s' 'FAIL'
	fi
}

tf_summary_display_status() {
	local status="$1"

	case "${status}" in
	fail)
		printf '%s' 'FAIL'
		;;
	skip)
		printf '%s' 'skip'
		;;
	*)
		printf '%s' 'ok'
		;;
	esac
}

run_summary_has_failures() {
	local tf_status=""

	if [ "${#RUN_SUMMARY_BUILD_FAILED_HOSTS[@]}" -gt 0 ] ||
		[ "${#RUN_SUMMARY_SNAPSHOT_FAILED_HOSTS[@]}" -gt 0 ] ||
		[ "${#RUN_SUMMARY_DEPLOY_FAILED_HOSTS[@]}" -gt 0 ] ||
		[ "${#RUN_SUMMARY_HEALTH_FAILED_HOSTS[@]}" -gt 0 ] ||
		[ "${#RUN_SUMMARY_ROLLBACK_FAILED_HOSTS[@]}" -gt 0 ]; then
		return 0
	fi

	for tf_status in "${RUN_SUMMARY_TF_STATUSES[@]}"; do
		if [ "${tf_status}" = "fail" ]; then
			return 0
		fi
	done

	return 1
}

host_summary_timing_suffix() {
	local node="$1" build_duration="" deploy_duration=""
	local build_duration_file="" deploy_duration_file=""
	local -a parts=()

	if [ -n "${RUN_SUMMARY_BUILD_STATUS_DIR:-}" ]; then
		build_duration_file="$(phase_dir_item_duration_file "${RUN_SUMMARY_BUILD_STATUS_DIR}" "${node}")"
		if build_duration="$(read_duration_file "${build_duration_file}" 2>/dev/null)"; then
			parts+=("build $(format_duration "${build_duration}")")
		fi
	fi
	if [ -n "${RUN_SUMMARY_DEPLOY_STATUS_DIR:-}" ]; then
		deploy_duration_file="$(phase_dir_item_duration_file "${RUN_SUMMARY_DEPLOY_STATUS_DIR}" "${node}")"
		if deploy_duration="$(read_duration_file "${deploy_duration_file}" 2>/dev/null)"; then
			parts+=("deploy $(format_duration "${deploy_duration}")")
		fi
	fi

	if [ "${#parts[@]}" -eq 0 ]; then
		return 0
	fi
	printf ' (%s)' "$(join_by_comma "${parts[@]}")"
}

format_summary_duration_or_dash() {
	local seconds="${1:-}"

	if [ -n "${seconds}" ]; then
		format_duration "${seconds}"
	else
		printf '%s' '-'
	fi
}

print_run_summary() {
	local final_rc="$1" node="" status=""
	local -a failed_summary_hosts=()
	local tf_label="" tf_status="" tf_display_status=""
	local total_duration_secs="" timing_suffix=""
	local total_duration="" build_duration="" deploy_duration="" runtime_suffix=""
	local -a failed_summary_tf=()
	local -a runtime_parts=()
	local colored_tf_status="" result_label="success" result_color="${_NIXBOT_C_GREEN}"
	local warnings_file="" observation=""
	local -a advisory_warnings=()

	log_section "Phase: Summary"
	echo "Action: ${RUN_SUMMARY_ACTION:-${ACTION}}" >&2
	if [ -n "${RUN_SUMMARY_STARTED_AT:-}" ]; then
		echo "Started: ${RUN_SUMMARY_STARTED_AT}" >&2
	fi
	if [ -n "${RUN_SUMMARY_STARTED_EPOCH:-}" ]; then
		total_duration_secs="$(elapsed_seconds "${RUN_SUMMARY_STARTED_EPOCH}")"
	fi
	echo "Hosts:" >&2
	if [ "${#RUN_SUMMARY_SELECTED_HOSTS[@]}" -eq 0 ]; then
		echo "  - (none)" >&2
	fi
	for node in "${RUN_SUMMARY_SELECTED_HOSTS[@]}"; do
		status="$(host_final_status \
			"${RUN_SUMMARY_ACTION:-${ACTION}}" \
			"${node}" \
			RUN_SUMMARY_FULLY_SKIPPED_HOSTS \
			RUN_SUMMARY_BUILD_OK_HOSTS \
			RUN_SUMMARY_BUILD_FAILED_HOSTS \
			RUN_SUMMARY_SNAPSHOT_FAILED_HOSTS \
			RUN_SUMMARY_DEPLOY_OK_HOSTS \
			RUN_SUMMARY_DEPLOY_SKIPPED_HOSTS \
			RUN_SUMMARY_DEPLOY_FAILED_HOSTS \
			RUN_SUMMARY_OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS \
			RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS \
			RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS \
			RUN_SUMMARY_ROLLBACK_OK_HOSTS \
			RUN_SUMMARY_ROLLBACK_FAILED_HOSTS \
			RUN_SUMMARY_DEPLOY_FAILED_ROLLBACK_OK_HOSTS \
			RUN_SUMMARY_DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS \
			RUN_SUMMARY_HEALTH_FAILED_HOSTS \
			RUN_SUMMARY_HEALTH_FAILED_ROLLBACK_OK_HOSTS \
			RUN_SUMMARY_HEALTH_FAILED_ROLLBACK_FAILED_HOSTS)"

		timing_suffix="$(host_summary_timing_suffix "${node}")"
		format_summary_host_line "${node}" "${status}" "${timing_suffix}" >&2
		echo >&2
		if [[ "${status}" == FAIL* ]]; then
			failed_summary_hosts+=("${node}: ${status}")
		fi
		if [ -n "${NIXBOT_DIAG_DIR:-}" ]; then
			warnings_file="$(phase_item_log_file "${NIXBOT_DIAG_DIR}" health "${node}").warnings"
			if [ -s "${warnings_file}" ]; then
				while IFS= read -r observation; do
					advisory_warnings+=("${node}: ${observation}")
				done <"${warnings_file}"
			fi
		fi
	done
	if [ "${#advisory_warnings[@]}" -gt 0 ]; then
		echo "Advisory rollout health warnings:" >&2
		for observation in "${advisory_warnings[@]}"; do
			printf '%s\n' "$(colorize "${_NIXBOT_C_YELLOW}" "  - ${observation}")" >&2
		done
		result_label="success with warnings"
		result_color="${_NIXBOT_C_YELLOW}"
	fi
	echo "Terraform:" >&2
	if [ "${#RUN_SUMMARY_TF_LABELS[@]}" -eq 0 ]; then
		echo "  - (none)" >&2
	fi
	for ((i = 0; i < ${#RUN_SUMMARY_TF_LABELS[@]}; i++)); do
		tf_label="${RUN_SUMMARY_TF_LABELS[$i]}"
		tf_status="${RUN_SUMMARY_TF_STATUSES[$i]}"
		tf_display_status="$(tf_summary_display_status "${tf_status}")"
		colored_tf_status="$(colorize "$(status_color_code "${tf_display_status}")" "${tf_display_status}")"
		echo "  - ${tf_label}: ${colored_tf_status}" >&2
		if [ "${tf_status}" = "fail" ]; then
			failed_summary_tf+=("${tf_label}: FAIL (tf)")
		fi
	done
	total_duration="$(format_summary_duration_or_dash "${total_duration_secs}")"
	build_duration="$(format_summary_duration_or_dash "${RUN_SUMMARY_BUILD_DURATION_SECS:-}")"
	deploy_duration="$(format_summary_duration_or_dash "${RUN_SUMMARY_DEPLOY_DURATION_SECS:-}")"
	if [ -n "${RUN_SUMMARY_BUILD_DURATION_SECS:-}" ]; then
		runtime_parts+=("build: ${build_duration}")
	fi
	if [ -n "${RUN_SUMMARY_DEPLOY_DURATION_SECS:-}" ]; then
		runtime_parts+=("deploy: ${deploy_duration}")
	fi
	if [ "${#runtime_parts[@]}" -gt 0 ]; then
		runtime_suffix=" ($(join_by_comma "${runtime_parts[@]}"))"
	fi
	echo "Run time: ${total_duration}${runtime_suffix}" >&2
	if [ "${#failed_summary_hosts[@]}" -gt 0 ] || [ "${#failed_summary_tf[@]}" -gt 0 ]; then
		printf '\n%s!!!!!!!!!! FAILURE !!!!!!!!!!%s\n' \
			"$(should_use_color && printf '%s' "${_NIXBOT_C_RED}" || true)" \
			"$(should_use_color && printf '%s' "${_NIXBOT_C_RESET}" || true)" >&2
		for node in "${failed_summary_hosts[@]}"; do
			echo "  - ${node}" >&2
		done
		for tf_label in "${failed_summary_tf[@]}"; do
			echo "  - ${tf_label}" >&2
		done
	fi
	if [ "${final_rc}" -ne 0 ] && [ -n "${NIXBOT_DIAG_DIR}" ]; then
		NIXBOT_KEEP_DIAG_DIR=1
	fi
	if [ "${NIXBOT_KEEP_DIAG_DIR:-0}" -eq 1 ] && [ -n "${NIXBOT_DIAG_DIR}" ]; then
		keep_diag_dir
	fi
	if [ "${final_rc}" -ne 0 ]; then
		result_label="failure"
		result_color="${_NIXBOT_C_RED}"
	fi
	printf '\nResult: %s\n' "$(colorize "${result_color}" "${result_label}")" >&2
}

clear_run_summary_state() {
	RUN_SUMMARY_ACTION=""
	RUN_SUMMARY_STARTED_AT="${NIXBOT_RUN_STARTED_AT:-}"
	RUN_SUMMARY_STARTED_EPOCH="${NIXBOT_RUN_STARTED_EPOCH:-}"
	RUN_SUMMARY_SELECTED_HOSTS=()
	RUN_SUMMARY_FULLY_SKIPPED_HOSTS=()
	RUN_SUMMARY_BUILD_OK_HOSTS=()
	RUN_SUMMARY_BUILD_FAILED_HOSTS=()
	RUN_SUMMARY_SNAPSHOT_FAILED_HOSTS=()
	RUN_SUMMARY_DEPLOY_OK_HOSTS=()
	RUN_SUMMARY_DEPLOY_SKIPPED_HOSTS=()
	RUN_SUMMARY_DEPLOY_FAILED_HOSTS=()
	RUN_SUMMARY_OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS=()
	RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS=()
	RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS=()
	RUN_SUMMARY_ROLLBACK_OK_HOSTS=()
	RUN_SUMMARY_ROLLBACK_FAILED_HOSTS=()
	RUN_SUMMARY_DEPLOY_FAILED_ROLLBACK_OK_HOSTS=()
	RUN_SUMMARY_DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS=()
	RUN_SUMMARY_HEALTH_FAILED_HOSTS=()
	RUN_SUMMARY_HEALTH_FAILED_ROLLBACK_OK_HOSTS=()
	RUN_SUMMARY_HEALTH_FAILED_ROLLBACK_FAILED_HOSTS=()
	RUN_SUMMARY_TF_LABELS=()
	RUN_SUMMARY_TF_STATUSES=()
	RUN_SUMMARY_BUILD_DURATION_SECS=""
	RUN_SUMMARY_DEPLOY_DURATION_SECS=""
	RUN_SUMMARY_BUILD_STATUS_DIR=""
	RUN_SUMMARY_DEPLOY_STATUS_DIR=""
}

set_run_summary_host_state() {
	local action="$1" selected_hosts_name="$2"
	local fully_skipped_hosts_name="$3" build_ok_hosts_name="$4" build_failed_hosts_name="$5"
	local snapshot_failed_hosts_name="$6" deploy_ok_hosts_name="$7"
	local deploy_skipped_hosts_name="$8" deploy_failed_hosts_name="$9"
	local optional_snapshot_skipped_hosts_name="${10}" optional_rollback_ok_hosts_name="${11}"
	local optional_rollback_failed_hosts_name="${12}"
	local rollback_ok_hosts_name="${13}" rollback_failed_hosts_name="${14}"
	local deploy_failed_rollback_ok_hosts_name="${15}"
	local deploy_failed_rollback_failed_hosts_name="${16}"
	local health_failed_hosts_name="${17}" health_failed_rollback_ok_hosts_name="${18}"
	local health_failed_rollback_failed_hosts_name="${19}"
	local -n srshs_selected_hosts_in_ref="${selected_hosts_name}"
	local -n srshs_fully_skipped_hosts_in_ref="${fully_skipped_hosts_name}"
	local -n srshs_build_ok_hosts_in_ref="${build_ok_hosts_name}"
	local -n srshs_build_failed_hosts_in_ref="${build_failed_hosts_name}"
	# shellcheck disable=SC2178
	local -n srshs_snapshot_failed_hosts_in_ref="${snapshot_failed_hosts_name}"
	local -n srshs_deploy_ok_hosts_in_ref="${deploy_ok_hosts_name}"
	local -n srshs_deploy_skipped_hosts_in_ref="${deploy_skipped_hosts_name}"
	# shellcheck disable=SC2178
	local -n srshs_deploy_failed_hosts_in_ref="${deploy_failed_hosts_name}"
	local -n srshs_optional_snapshot_skipped_hosts_in_ref="${optional_snapshot_skipped_hosts_name}"
	local -n srshs_optional_rollback_ok_hosts_in_ref="${optional_rollback_ok_hosts_name}"
	local -n srshs_optional_rollback_failed_hosts_in_ref="${optional_rollback_failed_hosts_name}"
	local -n srshs_rollback_ok_hosts_in_ref="${rollback_ok_hosts_name}"
	local -n srshs_rollback_failed_hosts_in_ref="${rollback_failed_hosts_name}"
	local -n srshs_deploy_failed_rollback_ok_hosts_in_ref="${deploy_failed_rollback_ok_hosts_name}"
	local -n srshs_deploy_failed_rollback_failed_hosts_in_ref="${deploy_failed_rollback_failed_hosts_name}"
	local -n srshs_health_failed_hosts_in_ref="${health_failed_hosts_name}"
	local -n srshs_health_failed_rollback_ok_hosts_in_ref="${health_failed_rollback_ok_hosts_name}"
	local -n srshs_health_failed_rollback_failed_hosts_in_ref="${health_failed_rollback_failed_hosts_name}"

	# shellcheck disable=SC2034
	{
		RUN_SUMMARY_ACTION="${action}"
		RUN_SUMMARY_SELECTED_HOSTS=("${srshs_selected_hosts_in_ref[@]}")
		RUN_SUMMARY_FULLY_SKIPPED_HOSTS=("${srshs_fully_skipped_hosts_in_ref[@]}")
		RUN_SUMMARY_BUILD_OK_HOSTS=("${srshs_build_ok_hosts_in_ref[@]}")
		RUN_SUMMARY_BUILD_FAILED_HOSTS=("${srshs_build_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_SNAPSHOT_FAILED_HOSTS=("${srshs_snapshot_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_DEPLOY_OK_HOSTS=("${srshs_deploy_ok_hosts_in_ref[@]}")
		RUN_SUMMARY_DEPLOY_SKIPPED_HOSTS=("${srshs_deploy_skipped_hosts_in_ref[@]}")
		RUN_SUMMARY_DEPLOY_FAILED_HOSTS=("${srshs_deploy_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_OPTIONAL_DEPLOY_SNAPSHOT_SKIPPED_HOSTS=("${srshs_optional_snapshot_skipped_hosts_in_ref[@]}")
		RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS=("${srshs_optional_rollback_ok_hosts_in_ref[@]}")
		RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS=("${srshs_optional_rollback_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_ROLLBACK_OK_HOSTS=("${srshs_rollback_ok_hosts_in_ref[@]}")
		RUN_SUMMARY_ROLLBACK_FAILED_HOSTS=("${srshs_rollback_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_DEPLOY_FAILED_ROLLBACK_OK_HOSTS=("${srshs_deploy_failed_rollback_ok_hosts_in_ref[@]}")
		RUN_SUMMARY_DEPLOY_FAILED_ROLLBACK_FAILED_HOSTS=("${srshs_deploy_failed_rollback_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_HEALTH_FAILED_HOSTS=("${srshs_health_failed_hosts_in_ref[@]}")
		RUN_SUMMARY_HEALTH_FAILED_ROLLBACK_OK_HOSTS=("${srshs_health_failed_rollback_ok_hosts_in_ref[@]}")
		RUN_SUMMARY_HEALTH_FAILED_ROLLBACK_FAILED_HOSTS=("${srshs_health_failed_rollback_failed_hosts_in_ref[@]}")
	}
}

record_tf_run_summary() {
	local phase="$1" project_name="$2" status="$3"

	RUN_SUMMARY_TF_LABELS+=("${phase}/${project_name}")
	RUN_SUMMARY_TF_STATUSES+=("${status}")
}

# End logging helpers.

##### Dispatch #####

ensure_runtime_shell() {
	local script_path="" script_dir="" flake_path=""
	local -a nix_shell_cmd=()
	local -a runtime_env=(NIXBOT_IN_NIX_SHELL=1)

	if [ "${RUNTIME_SHELL_FLAG}" = "1" ]; then
		return
	fi

	require_cmds nix

	script_path="${BASH_SOURCE[0]:-$0}"
	script_dir="$(cd "$(dirname "${script_path}")" && pwd -P)"
	if [ -n "${SSH_ORIGINAL_COMMAND:-}" ]; then
		nix_shell_cmd=(nix --quiet --no-warn-dirty shell "${NIXBOT_RUNTIME_INSTALLABLES[@]}")
	else
		flake_path="$(git -C "${script_dir}" rev-parse --show-toplevel 2>/dev/null || true)"
		if [ -z "${flake_path}" ]; then
			flake_path="$(cd "${script_dir}/../.." && pwd -P)"
		fi
		nix_shell_cmd=(nix --quiet --no-warn-dirty shell --inputs-from "${flake_path}" "${NIXBOT_RUNTIME_INSTALLABLES[@]}")
	fi

	if [ -n "${NIXBOT_CONFIG_PATH:-}" ]; then
		runtime_env+=(NIXBOT_CONFIG_OVERRIDE_PATH="${NIXBOT_CONFIG_OVERRIDE_PATH}")
	fi

	exec "${nix_shell_cmd[@]}" -c env "${runtime_env[@]}" bash "${script_path}" "$@"
}

ensure_runtime_tools() {
	require_cmds "${NIXBOT_RUNTIME_COMMANDS[@]}"
}

ensure_runtime_ready() {
	ensure_runtime_shell "$@"
	ensure_runtime_tools
}

run_deps_action() {
	ensure_runtime_ready "$@"
}

run_check_deps_action() {
	ensure_runtime_tools
}

run_version_action() {
	printf '%s\n' "${NIXBOT_VERSION}"
}

run_list_hosts_action() {
	local selected_json=""

	prepare_run_context selected_json
	print_config_override_line
	print_selected_groups_block
	print_selected_hosts_block "${selected_json}"
}

run_list_groups_action() {
	local config_json="" config_bundle=""

	config_bundle="$(load_deploy_config_bundle "${NIXBOT_CONFIG_PATH}")"
	config_json="$(jq -c '.config' <<<"${config_bundle}")"
	init_deploy_settings "${config_json}" "${config_bundle}" 0
	print_config_override_line
	print_groups_block
}

deps_action_help_requested() {
	[ "$#" -gt 0 ] && { [ "$1" = "-h" ] || [ "$1" = "--help" ]; }
}

require_no_extra_action_args() {
	local action_name="$1"
	shift

	[ "$#" -eq 0 ] || die "${action_name} does not accept additional arguments"
}

hydrate_request_args_from_ssh_command() {
	local -n hrafsc_request_args_out_ref="$1"
	local encoded_prefix="${NIXBOT_SSH_ARGV_PREFIX} "
	local encoded_args=""

	if [ "${#hrafsc_request_args_out_ref[@]}" -ge 1 ] &&
		[ "${hrafsc_request_args_out_ref[0]}" = "${NIXBOT_SSH_ARGV_PREFIX}" ]; then
		encoded_args="${hrafsc_request_args_out_ref[1]:-}"
		[ -n "${encoded_args}" ] || die "Empty encoded argv payload"
		mapfile -d '' -t hrafsc_request_args_out_ref < <(decode_ssh_command_args "${encoded_args}") ||
			die "Failed to decode argv payload"
		return
	fi

	if [ "${#hrafsc_request_args_out_ref[@]}" -ne 0 ] || [ -z "${SSH_ORIGINAL_COMMAND:-}" ]; then
		return
	fi

	if [[ "${SSH_ORIGINAL_COMMAND}" == "${encoded_prefix}"* ]]; then
		encoded_args="${SSH_ORIGINAL_COMMAND#"${encoded_prefix}"}"
		[ -n "${encoded_args}" ] || die "Empty forced-command argv payload"
		mapfile -d '' -t hrafsc_request_args_out_ref < <(decode_ssh_command_args "${encoded_args}") ||
			die "Failed to decode forced-command argv payload"
		return
	fi

	case "${SSH_ORIGINAL_COMMAND}" in
	*[\`\$\(\)\{\}\;\&\|\<\>\\\'\"]*)
		die "Unsupported SSH forced-command syntax. Use nixbot --ci-trigger or an unquoted simple argv form."
		;;
	esac

	read -r -a hrafsc_request_args_out_ref <<<"${SSH_ORIGINAL_COMMAND}"
	if [ "${#hrafsc_request_args_out_ref[@]}" -gt 0 ] && [ "${hrafsc_request_args_out_ref[0]}" = "--" ]; then
		hrafsc_request_args_out_ref=("${hrafsc_request_args_out_ref[@]:1}")
	fi
	if [ "${#hrafsc_request_args_out_ref[@]}" -gt 0 ]; then
		case "${hrafsc_request_args_out_ref[0]}" in
		nixbot | */nixbot | nixbot.sh | */nixbot.sh)
			hrafsc_request_args_out_ref=("${hrafsc_request_args_out_ref[@]:1}")
			;;
		esac
	fi
	if [ "${#hrafsc_request_args_out_ref[@]}" -ge 1 ] &&
		[ "${hrafsc_request_args_out_ref[0]}" = "${NIXBOT_SSH_ARGV_PREFIX}" ]; then
		encoded_args="${hrafsc_request_args_out_ref[1]:-}"
		[ -n "${encoded_args}" ] || die "Empty encoded argv payload"
		mapfile -d '' -t hrafsc_request_args_out_ref < <(decode_ssh_command_args "${encoded_args}") ||
			die "Failed to decode argv payload"
	fi
}

run_deploy_request_action() {
	local selected_json="$1"
	local action_rc=0 host_local_lock_acquired=0

	if action_should_acquire_host_local_lock; then
		acquire_host_local_lock "${ACTION}" || return "$?"
		host_local_lock_acquired=1
	fi

	if [ "${ACTION}" = "run" ]; then
		run_all_action "${selected_json}" || action_rc="$?"
	elif action_is_tf_only "${ACTION}"; then
		run_tf_only_action || action_rc="$?"
	else
		run_hosts "${selected_json}" || action_rc="$?"
	fi
	if [ "${host_local_lock_acquired}" -eq 1 ]; then
		release_host_local_lock
	fi
	return "${action_rc}"
}

run_all_action() {
	local selected_json="$1"

	run_tf_phases dns platform || return
	run_hosts "${selected_json}" || return
	run_tf_phases apps || return
}

run_requested_action() {
	local selected_json="" action_rc=0

	if action_uses_build_strategy "${ACTION}"; then
		require_build_strategy || return "$?"
		[ "${BUILD_STRATEGY_EFFECTIVE}" = nix ] || die "agent build strategy runs only through its own backend"
	fi

	if action_is_tf_only "${ACTION}"; then
		log_section "nixbot"
		echo "Version: ${NIXBOT_VERSION}" >&2
		echo "Action: ${ACTION}" >&2
		echo "Started: ${NIXBOT_RUN_STARTED_AT}" >&2
		echo "Decrypt identities: $(announce_age_decrypt_identity_candidates)" >&2
	else
		prepare_run_context selected_json
		log_run_context "${selected_json}"
	fi

	run_deploy_request_action "${selected_json}" || action_rc="$?"

	if [ "${action_rc}" -eq 0 ] && run_summary_has_failures; then
		action_rc=1
	fi

	print_run_summary "${action_rc}"
	return "${action_rc}"
}

##### Main #####

main() {
	local -a request_args=("$@")

	init_vars
	configure_github_nix_access_token
	capture_initial_tty_state
	trap cleanup_trap EXIT
	trap request_hangup HUP
	trap 'request_cancel 130 INT' INT
	trap 'request_cancel 143 TERM' TERM

	hydrate_request_args_from_ssh_command request_args

	if [ "${#request_args[@]}" -eq 0 ]; then
		usage
		return 0
	fi

	case "${request_args[0]}" in
	build-controller | owned)
		# Rust owns durable intent, reconnect and settlement; no Bash scheduler.
		exec abird-host-manager fleet "${request_args[@]}"
		;;
	repo)
		[ "${#request_args[@]}" -eq 2 ] || die "Usage: nixbot repo sync"
		[ "${request_args[1]}" = "sync" ] || die "Unknown repo action: ${request_args[1]}"
		reject_managed_config_override
		run_repo_sync_action
		return
		;;
	--clean)
		ACTION="clean"
		if [ "${#request_args[@]}" -gt 1 ] && [[ "${request_args[1]}" != --* ]]; then
			NIXBOT_CLEAN_MODE="${request_args[1]}"
			request_args=("${request_args[@]:2}")
		else
			NIXBOT_CLEAN_MODE="auto"
			request_args=("${request_args[@]:1}")
		fi
		;;
	--clean=*)
		ACTION="clean"
		NIXBOT_CLEAN_MODE="${request_args[0]#--clean=}"
		request_args=("${request_args[@]:1}")
		;;
	--list-hosts)
		ACTION="list-hosts"
		request_args=("${request_args[@]:1}")
		;;
	--list-groups)
		ACTION="list-groups"
		request_args=("${request_args[@]:1}")
		;;
	deps)
		if deps_action_help_requested "${request_args[@]:1}"; then
			usage
			return 0
		fi
		require_no_extra_action_args "deps" "${request_args[@]:1}"
		reject_managed_config_override
		run_deps_action "$@"
		return
		;;
	check-deps)
		if deps_action_help_requested "${request_args[@]:1}"; then
			usage
			return 0
		fi
		require_no_extra_action_args "check-deps" "${request_args[@]:1}"
		reject_managed_config_override
		run_check_deps_action
		return
		;;
	version)
		if deps_action_help_requested "${request_args[@]:1}"; then
			usage
			return 0
		fi
		require_no_extra_action_args "version" "${request_args[@]:1}"
		reject_managed_config_override
		run_version_action
		return
		;;
	run | deploy | build | dev-build | tf | tf-dns | tf-platform | tf-apps | check-bootstrap | clean | tf/*)
		ACTION="${request_args[0]}"
		request_args=("${request_args[@]:1}")
		;;
	tofu)
		reject_managed_config_override
		ensure_runtime_ready "$@"
		run_tofu_wrapper "${request_args[@]:1}"
		return
		;;
	help | -h | --help)
		reject_managed_config_override
		usage
		return 0
		;;
	*)
		usage
		die "Unknown subcommand: ${request_args[0]}"
		;;
	esac

	# Agent requests belong to the installed manager, before any Nix bootstrap.
	parse_args "${request_args[@]}"
	if action_uses_build_strategy "${ACTION}" && [ "${BUILD_STRATEGY_REQUEST:-auto}" = agent ]; then
		delegate_agent_strategy "${request_args[@]}"
	fi
	if [ "${CI_TRIGGER}" -eq 0 ] && action_uses_build_strategy "${ACTION}"; then
		require_build_strategy || return "$?"
	fi
	reject_managed_config_override
	ensure_runtime_ready "$@"
	if [ "${ACTION}" != "clean" ]; then
		cleanup_stale_runtime_dirs
	fi
	if [ "${ACTION}" = "list-hosts" ]; then
		[ -z "${SHA}" ] || die "--list-hosts uses the current checkout; --sha is unsupported"
		[ "${CI_TRIGGER}" -eq 0 ] || die "--list-hosts is local-only and cannot run through --ci-trigger"
		run_list_hosts_action
		return
	fi
	if [ "${ACTION}" = "list-groups" ]; then
		[ -z "${SHA}" ] || die "--list-groups uses the current checkout; --sha is unsupported"
		[ "${CI_TRIGGER}" -eq 0 ] || die "--list-groups is local-only and cannot run through --ci-trigger"
		run_list_groups_action
		return
	fi
	if [ "${ACTION}" = "clean" ]; then
		[ -z "${SHA}" ] || die "clean uses the current checkout; --sha is unsupported"
	fi
	if [ "${CI_TRIGGER}" -eq 1 ]; then
		[ "${ACTION}" != "dev-build" ] || die "dev-build is local-only and cannot run through --ci-trigger"
		run_ci_trigger
		return
	fi
	if [ "${ACTION}" = "clean" ]; then
		local clean_rc=0
		if action_should_acquire_host_local_lock; then
			acquire_host_local_lock "${ACTION}" || return "$?"
		fi
		run_clean_action || clean_rc="$?"
		release_host_local_lock
		return "${clean_rc}"
	fi

	if [ "${ACTION}" != "dev-build" ]; then
		prepare_repo_worktree
		reexec_repo_script_if_needed "${ACTION}" "${request_args[@]}"
	else
		if [ "${ACTION}" = "dev-build" ]; then
			prepare_dev_build_workspace
		fi
	fi

	run_requested_action
}

main "$@"
