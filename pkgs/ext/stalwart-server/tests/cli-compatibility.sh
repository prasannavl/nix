#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	printf 'Usage: bash %s QUALIFIED_ARCHIVE QUALIFIED_ARCHIVE_SHA256\n' "${0##*/}"
	printf '   or: bash %s --upstream-release stalwart-upstream-MAJOR_MINOR_PATCH\n' "${0##*/}"
	printf 'Release: compare the patched image, then a digest-pinned upstream (not an edition check).\n'
	printf 'Archive: supply a single image and its hash from an independent OSS-only review.\n'
}

cleanup() {
	local status="$1" scratch_root="$2" scratch="$3" scenario_started="$4"
	if [[ "$scratch_root" != /*/tmp || "${scratch%/*}" != "$scratch_root" ||
		! "${scratch##*/}" =~ ^sc\.[[:alnum:]]{6}$ || ! -d "$scratch" ||
		"$(realpath -e -- "$scratch")" != "$scratch" ]]; then
		printf 'Refusing to clean unexpected fixture directory: %s\n' "$scratch" >&2
		exit 1
	fi
	if [ -x "$scratch/bin/podman" ]; then
		if [[ "$scenario_started" == true ]]; then
			"$scratch/bin/podman" rm --force --all >/dev/null || status=1
		fi
		if [ "$status" -ne 0 ] && [ -s "$scratch/recovery.log" ]; then
			printf '\nLast Stalwart fixture recovery log:\n' >&2
			tail -n 40 -- "$scratch/recovery.log" >&2 || true
		fi
		"$scratch/bin/podman" unshare rm -rf -- "$scratch" || status=1
	fi
	rm -rf -- "$scratch" || status=1
	exit "$status"
}

helper() {
	: >"$scratch/recovery.log"
	# Wall-clock cap beyond the helper's normal readiness and cleanup budgets.
	# shellcheck disable=SC2016
	timeout --verbose --kill-after=10s 180s bash -c 'source "$0"; main "$@"' "$helper_script" "$@"
}

write_plan() {
	jq -nc --arg description "$1" '{"@type":"update",object:"Domain",id:"fixture-domain",value:{name:"cli.example.test",description:$description}}' >"$STALWART_PLAN_HOST_PATH"
}

snapshot() {
	helper recovery-cli query Domain --where name=cli.example.test --fields id,name,description --json |
		jq -cSe -s 'if length == 1 and .[0].name == "cli.example.test" and (.[0].id | type == "string" and length > 0) then .[0] else error("expected one fixture domain with an ID") end'
}

account_snapshot() {
	helper recovery-cli query Account --where name=fixture-user --fields id,name,domainId,roles,description --json | jq -cS -s .
}

expect_snapshot() {
	local actual
	# A failed query can still produce matching JSON (notably an empty []).
	actual="$("$1")" || return
	test "$actual" = "$2"
}

write_role() {
	jq -nc --arg description "$1" '[{name:"fixture-user",domainId:"fixture-domain",role:"User",description:$description}]' >"$STALWART_USER_ROLES_HOST_PATH"
}

assert_no_recovery_container() {
	local status=0
	podman container exists "$STALWART_RECOVERY_CONTAINER" || status=$?
	if [ "$status" -ne 1 ]; then
		printf 'Expected no recovery container (podman exit: %s)\n' "$status" >&2
		return 1
	fi
}

expect_plan_rejection() {
	local -a result=(0 0)
	# Valid JSON survives helper preflight. Only CLI apply parses this operation.
	printf '%s\n' '{"@type":"invalid-operation","object":"Domain"}' >"$STALWART_PLAN_HOST_PATH"
	# Match the pinned parser's stderr, not stdout, Podman argv or recovery logs.
	# Drain stderr (not grep -q) so SIGPIPE can't change the helper exit status.
	# shellcheck disable=SC2016 # Backticks are literal CLI output.
	helper apply 2>&1 >/dev/null |
		grep '^error: invalid plan NDJSON on line 1: unknown variant `invalid-operation`, expected ' >/dev/null ||
		result=("${PIPESTATUS[@]}")
	if ((result[0] != 1 || result[1] != 0)); then
		printf 'Expected CLI invalid-operation diagnostic and exit 1 (helper=%s, match=%s)\n' "${result[@]}" >&2
		return 1
	fi
}

test_image() {
	local target="$1" image="$2" port before after account updated variable
	local work="$scratch/$target"
	scenario_started=true
	printf '\nTesting Stalwart CLI with %s\n' "$target"
	for variable in "${!STALWART_@}"; do
		unset "$variable"
	done
	mkdir -p "$work"/{data,locks}
	port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
	export XDG_RUNTIME_DIR="$work/locks"
	export STALWART_CLI_BIN="$cli/bin/stalwart-cli" STALWART_IMAGE="$image"
	export STALWART_CONTAINER=cli-contract-unused STALWART_RECOVERY_CONTAINER=cli-contract-recovery
	export STALWART_CONFIG_HOST_PATH="$work/config.json" STALWART_DATA_DIR="$work/data"
	export STALWART_CREDENTIALS_FILE="$work/credentials" STALWART_KANIDM_LDAP_TOKEN_HOST_PATH="$work/ldap"
	export STALWART_PLAN_HOST_PATH="$work/plan.ndjson" STALWART_PLAN_CONTAINER_PATH=/etc/stalwart/plan.ndjson
	export STALWART_DOMAIN_ID=fixture-domain STALWART_DOMAIN_NAME=cli.example.test
	export STALWART_DECLARATIVE_STATE_DIR="$work/state"
	export STALWART_USER_ROLES_HOST_PATH="$work/roles.json" STALWART_PRUNE_USERS=true
	export STALWART_RECOVERY_URL="http://127.0.0.1:$port" STALWART_RECOVERY_HOST_PORT="$port"
	printf '%s\n' '{"@type":"RocksDb","path":"/var/lib/stalwart"}' >"$STALWART_CONFIG_HOST_PATH"
	printf 'admin:%s\n' "$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')" >"$STALWART_CREDENTIALS_FILE"
	printf 'unused fixture token\n' >"$STALWART_KANIDM_LDAP_TOKEN_HOST_PATH"

	write_plan original
	helper apply-startup
	before="$(snapshot)"
	jq -e '.description == "original"' <<<"$before"

	write_plan changed
	write_role original
	helper dry-run
	expect_snapshot snapshot "$before"
	expect_snapshot account_snapshot '[]'
	helper apply
	after="$(snapshot)"
	jq -e --arg id "$(jq -er .id <<<"$before")" '.id == $id and .description == "changed"' <<<"$after"
	account="$(account_snapshot)"
	jq -e --arg domain "$(jq -er .id <<<"$after")" '
		length == 1 and (.[0] | .name == "fixture-user" and .domainId == $domain and
			.roles."@type" == "User" and .description == "original" and (.id | type == "string" and length > 0))
	' <<<"$account"
	write_role updated
	helper apply
	updated="$(jq -cS '.[0].description = "updated"' <<<"$account")"
	expect_snapshot account_snapshot "$updated"
	helper apply
	expect_snapshot snapshot "$after"
	expect_snapshot account_snapshot "$updated"
	helper dns-zone --json | jq -es 'length == 1 and (.[0].dnsZoneFile | type == "string" and length > 0)'

	printf '[]\n' >"$STALWART_USER_ROLES_HOST_PATH"
	helper apply
	expect_snapshot account_snapshot '[]'

	expect_plan_rejection
	assert_no_recovery_container
	expect_snapshot snapshot "$after"
	assert_no_recovery_container
}

setup_podman() {
	local podman_bin runtime_dir images
	podman_bin="$(type -P podman)"
	runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
	mkdir "$scratch/bin" "$scratch/home"
	printf '{"auths":{}}\n' >"$scratch/auth.json"
	# Empty user config/auth and no inherited remote connection or proxy.
	# Only detached recovery runs write the recovery log; CLI stdout is JSON.
	# shellcheck disable=SC2016
	{
		printf '#!/usr/bin/env bash\nrecovery_log=%q\n' "$scratch/recovery.log"
		cat <<'SH'
if [[ "${1-}" == run ]]; then
	shift
	if [[ "${1-}" == --detach ]]; then
		set -- --log-driver=k8s-file --log-opt "path=$recovery_log" "$@"
	fi
	set -- run --pull=never "$@"
fi
SH
		printf 'exec env -i HOME=%q PATH=%q XDG_RUNTIME_DIR=%q REGISTRY_AUTH_FILE=%q ' \
			"$scratch/home" "/run/wrappers/bin:$PATH" "$runtime_dir" "$scratch/auth.json"
		printf '%q --remote=false --root %q --runroot %q --tmpdir %q --storage-driver=vfs "$@"\n' \
			"$podman_bin" "$scratch/store" "$scratch/run" "$scratch/podman"
	} >"$scratch/bin/podman"
	chmod +x "$scratch/bin/podman"
	export PATH="$scratch/bin:$PATH"
	images="$(podman images --all --no-trunc --quiet)"
	if [[ -n "$images" ]]; then
		printf 'Fixture image store is not empty\n' >&2
		return 1
	fi
}

release_image() {
	local release="$1" version
	if [[ ! "$release" =~ ^stalwart-upstream-([0-9]+_[0-9]+_[0-9]+)$ ]]; then
		printf 'Expected a versioned stalwart-upstream release key\n' >&2
		return 64
	fi
	version="${BASH_REMATCH[1]//_/.}"
	# Select a flat attribute of this package's trusted metadata, not a caller expression.
	nix --offline eval --json --file "$root/pkgs/ext/stalwart-server/sources.nix" "$release" |
		jq -er --arg version "$version" '
			if .kind == "registry-tags" and .version == $version and
				.registry == "registry-1.docker.io" and (.repository | type == "string" and length > 0) and
				(.tagPrefix | type == "string") and (.imageDigest | type == "string" and test("\\Asha256:[0-9a-f]{64}\\z"))
			then "docker.io/\(.repository):\(.tagPrefix)\(.version)@\(.imageDigest)"
			else error("invalid Stalwart upstream release metadata") end'
}

test_release() {
	local patched_image
	cli="$scratch/cli"
	nix build --impure --out-link "$cli" --expr "$cli_expr"
	setup_podman
	nix build --out-link "$scratch/server" .#stalwart-server
	patched_image="$(nix eval --raw .#stalwart-server --apply 'pkg: pkg.passthru.imageRef')"
	podman load --input "$scratch/server"
	podman image exists "$patched_image"
	test_image patched "$patched_image"
	podman pull "$upstream_image"
	test_image "$release" "$upstream_image"
	printf '\nCLI compatibility passed on both pinned servers (not an edition check)\n'
}

test_archive() {
	local image
	podman load --input "$scratch/server.tar"
	image="$(podman images --all --no-trunc --quiet | sort -u)"
	if [[ ! "$image" =~ ^(sha256:)?[0-9a-f]{64}$ ]]; then
		printf 'Expected exactly one loaded image ID\n' >&2
		return 1
	fi
	test_image qualified "$image"
	printf '\nCLI behavior passed: archive sha256:%s, image %s (not an OSS attestation)\n' "$digest" "$image"
}

main() (
	local script root common_dir scratch_root scratch command cli_expr cli helper_script archive digest actual scenario_started=false
	local release upstream_image
	if [[ $# == 1 && ("$1" == -h || "$1" == --help) ]]; then
		usage
		return 0
	fi
	if [[ $# != 2 ]]; then
		usage >&2
		return 64
	fi
	script="$(realpath -e -- "${BASH_SOURCE[0]}")"
	root="$(cd "${script%/*}/../../../.." && pwd -P)"
	if [[ $1 == --upstream-release ]]; then
		release="$2"
		upstream_image="$(release_image "$release")" || return
	else
		if [[ ! -f "$1" || ! "$2" =~ ^[0-9a-f]{64}$ ]]; then
			usage >&2
			return 64
		fi
		archive="$(realpath -e -- "$1")"
		digest="$2"
	fi
	if [ "$(uname -s)" != Linux ] || [ "$(id -u)" -eq 0 ]; then
		printf 'Stalwart CLI compatibility needs a Linux user with rootless Podman\n' >&2
		return 1
	fi
	# Child shells must not reload caller service settings or bypass our wrapper.
	unset BASH_ENV
	unset -f podman
	for command in podman python3 jq nix git; do
		command -v "$command" >/dev/null || {
			printf 'Missing Stalwart CLI test dependency: %s\n' "$command" >&2
			return 1
		}
	done
	cd "$root"
	common_dir="$(git rev-parse --path-format=absolute --git-common-dir)"
	scratch_root="${common_dir%/*}/tmp"
	if [[ $scratch_root != /*/tmp || $(realpath -m -- "$scratch_root") != "$scratch_root" ]]; then
		printf 'Refusing unexpected fixture parent: %s\n' "$scratch_root" >&2
		return 1
	fi
	mkdir -p "$scratch_root"
	scratch="$(mktemp -d "$scratch_root/sc.XXXXXX")"
	trap 'cleanup "$?" "$scratch_root" "$scratch" "$scenario_started"' EXIT
	trap 'exit 130' INT
	trap 'exit 143' TERM
	helper_script="$(nix --offline eval --raw --impure --expr 'toString (import ./lib/inputs.nix).az.lib.services.stalwart.scripts.helper')"
	cli_expr='
		let
		  repo = (import ./lib/inputs.nix).az.lib.repo.flake.self { repoRoot = ./.; };
		  pkgs = import repo.inputs.nixpkgs {
		    system = builtins.currentSystem;
		    overlays = [ repo.overlays.default ];
		  };
		in pkgs.stalwart-cli'
	if [[ $1 == --upstream-release ]]; then
		test_release
	else
		# Hash the private copy Podman will consume, not a mutable caller path.
		cp --reflink=auto -- "$archive" "$scratch/server.tar"
		actual="$(sha256sum <"$scratch/server.tar")"
		if [[ "${actual%% *}" != "$digest" ]]; then
			printf 'Archive does not match the independently qualified SHA-256\n' >&2
			return 1
		fi
		cli="$(nix --offline eval --raw --impure --expr "$cli_expr.outPath")"
		if [[ ! -x "$cli/bin/stalwart-cli" ]]; then
			printf 'Repository-pinned CLI not available locally: %s\n' "$cli" >&2
			return 1
		fi
		setup_podman
		test_archive
	fi
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	main "$@"
fi
