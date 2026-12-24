#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/pi2dsh/update.sh [--version VERSION] [--force] [--report] [--ansi|--color=WHEN]

Regenerates sources.nix and runtime/{package.json,package-lock.json} together:
the runtime lock pins the npm release and its dependency closure. Candidates
are staged and built before any file is replaced.

Examples:
  lib/ext/pi2dsh/update.sh
  lib/ext/pi2dsh/update.sh --report
  lib/ext/pi2dsh/update.sh --version 0.28.0-next.1 --force

By default tracks the npm next dist-tag (the DSH 0.2.2 line).
EOF
}

init_vars() {
	SOURCES_FILE="${UNIT_DIR}/sources.nix"
	PACKAGE="pi2dsh"
	REGISTRY="https://registry.npmjs.org"
	FAKE_HASH="$(fake_output_hash)"
	init_update_options
	RUNTIME_DIR=""
	STAGING_DIR=""
	RESOLVED_VERSION=""
	NPM_DEPS_HASH=""
}

# shellcheck disable=SC2034 # AZ reads COLOR_MODE when reporting.
parse_args() {
	while [[ $# -gt 0 ]]; do
		case "$1" in
		--version | -v)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_VERSION="${2#v}"
			shift 2
			;;
		--force)
			FORCE=1
			shift
			;;
		--report)
			REPORT=1
			shift
			;;
		--ansi | --color)
			COLOR_MODE="always"
			shift
			;;
		--color=*)
			COLOR_MODE="${1#--color=}"
			shift
			;;
		--help | -h)
			usage
			exit 0
			;;
		*)
			die "Unknown argument: $1"
			;;
		esac
	done
	validate_color
	if ((REPORT && FORCE)); then
		die "--report cannot be combined with --force"
	fi
}

current_version() {
	nix eval --raw --file "$SOURCES_FILE" pi2dsh.version
}

resolve_version() {
	local selector="${REQUESTED_VERSION:-next}"
	local encoded="${PACKAGE/\//%2f}"

	RESOLVED_VERSION="$(curl -fsSL "${REGISTRY}/${encoded}/${selector}" | jq -er .version)" ||
		die "Could not resolve ${PACKAGE}@${selector}"
}

init_runtime() {
	mkdir -p "${REPO_ROOT}/tmp"
	RUNTIME_DIR="$(mktemp -d "${REPO_ROOT}/tmp/update-pi2dsh.XXXXXX")"
	STAGING_DIR="${RUNTIME_DIR}/unit"
}

cleanup() {
	case "${RUNTIME_DIR:-}" in
	"${REPO_ROOT}"/tmp/update-pi2dsh.??????) find "$RUNTIME_DIR" -depth -delete ;;
	esac
}

stage_lock() {
	mkdir -p "${STAGING_DIR}/runtime"
	cp "${UNIT_DIR}/default.nix" "${STAGING_DIR}/default.nix"
	jq -n --arg package "$PACKAGE" --arg version "$RESOLVED_VERSION" '{
		name: "pi2dsh-runtime",
		private: true,
		version: "0.0.0",
		dependencies: {($package): $version}
	}' >"${STAGING_DIR}/runtime/package.json"

	# Ignore user npm config so the lock always resolves against the public registry.
	: >"${RUNTIME_DIR}/npmrc"
	(
		cd "${STAGING_DIR}/runtime"
		NPM_CONFIG_USERCONFIG="${RUNTIME_DIR}/npmrc" npm install \
			--package-lock-only --ignore-scripts --no-audit --no-fund --no-update-notifier --legacy-peer-deps \
			--registry "${REGISTRY}/" --cache "${RUNTIME_DIR}/npm-cache" >/dev/null
	)
	jq -e --arg key "node_modules/${PACKAGE}" --arg version "$RESOLVED_VERSION" \
		'.packages[$key].version == $version' \
		"${STAGING_DIR}/runtime/package-lock.json" >/dev/null ||
		die "Generated lock does not pin ${PACKAGE}@${RESOLVED_VERSION}"
}

render_sources() {
	local npm_deps_hash="$1"

	cat <<EOF
{
  pi2dsh = {
    # npm release. update.sh regenerates runtime/, whose lock pins this release
    # (with DSH peers omitted) and its dependency closure; npmDepsHash covers that lock.
    kind = "npm";
    package = "${PACKAGE}";
    owner = "weijiafu14";
    repo = "pi2dsh";
    version = "${RESOLVED_VERSION}";
    npmDepsHash = "${npm_deps_hash}";
  };
}
EOF
}

build_staged() {
	build_staged_package "$STAGING_DIR"
}

compute_npm_deps_hash() {
	write_source_file "${STAGING_DIR}/sources.nix" render_sources "$FAKE_HASH"
	NPM_DEPS_HASH="$(fixed_output_hash npmDepsHash build_staged)"
	write_source_file "${STAGING_DIR}/sources.nix" render_sources "$NPM_DEPS_HASH"
}

install_files() {
	local name

	# The lock first, sources.nix last: the package asserts they agree.
	mkdir -p "${UNIT_DIR}/runtime"
	for name in package.json package-lock.json; do
		chmod 0644 "${STAGING_DIR}/runtime/${name}"
		mv "${STAGING_DIR}/runtime/${name}" "${UNIT_DIR}/runtime/${name}"
	done
	mv "${STAGING_DIR}/sources.nix" "$SOURCES_FILE"
}

main() {
	local current

	shopt -s inherit_errexit
	init_vars
	parse_args "$@"
	current="$(current_version)"
	resolve_version

	if ((REPORT)); then
		report_version pi2dsh "$current" "$RESOLVED_VERSION"
		return
	fi
	if ((!FORCE)) && [[ "$current" == "$RESOLVED_VERSION" ]]; then
		echo "pi2dsh sources.nix already at ${current}; skipping lock regeneration."
		echo "Use --force to regenerate the lock for the pinned version."
		return
	fi

	init_runtime
	trap cleanup EXIT
	stage_lock
	compute_npm_deps_hash
	build_staged >/dev/null
	install_files
	echo "Updated pi2dsh ${current} -> ${RESOLVED_VERSION} (npmDepsHash=${NPM_DEPS_HASH})"
}

# shellcheck disable=SC2034 # Read by the AZ unit runner.
update_requires=(nodejs_24)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	if [[ ${AB_UPDATE_UNIT:-} =~ ^/nix/store/[^/]+/bin/update-unit$ ]]; then
		exec "$AB_UPDATE_UNIT" "$0" "$@"
	fi
	unit="$(realpath -s -- "$0")"
	cd -- "$(git -C "$(dirname "$unit")" rev-parse --show-toplevel)"
	exec nix run --no-write-lock-file .#update.unit -- "$unit" "$@"
fi
