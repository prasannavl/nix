#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/bladebro/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]

Examples:
  lib/ext/bladebro/update.sh
  lib/ext/bladebro/update.sh --version 4.5.0
  lib/ext/bladebro/update.sh --force
  lib/ext/bladebro/update.sh --file lib/ext/bladebro/sources.nix
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	PACKAGE="bladebro"
	REGISTRY="https://registry.npmjs.org"
	init_update_options
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	SRC_HASH=""
	X64_LINUX_HASH=""
	AARCH64_LINUX_HASH=""
}

has_current_hashes() {
	local hash_count

	hash_count="$(grep -oE '"sha256-[^"]+"' "$RESOLVED_TARGET_FILE" | wc -l)"
	((hash_count >= 3))
}

print_no_update() {
	local current_version="$1"

	echo "bladebro sources.nix already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

get_release_metadata() {
	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="${REQUESTED_VERSION#v}"
		return
	fi

	RESOLVED_VERSION="$(curl -fsSL "${REGISTRY}/${PACKAGE}/latest" | jq -er .version)"
	[[ -n "$RESOLVED_VERSION" ]] || die "Could not resolve latest bladebro version"
}

prefetch_package() {
	local package="$1"
	local hash_var="$2"
	local url hash

	url="${REGISTRY}/${package}/-/${package}-${RESOLVED_VERSION}.tgz"
	hash="$(prefetch_sha256 "$url" --unpack)"
	printf -v "$hash_var" '%s' "$hash"
}

compute_hashes() {
	prefetch_package "$PACKAGE" SRC_HASH
	prefetch_package "bladebro-linux-x64" X64_LINUX_HASH
	prefetch_package "bladebro-linux-arm64" AARCH64_LINUX_HASH
}

render_file() {
	cat <<EOF
{
  bladebro = {
    kind = "npm";
    package = "${PACKAGE}";
    owner = "dondai44423";
    repo = "${PACKAGE}";
    version = "${RESOLVED_VERSION}";
    srcHash = "${SRC_HASH}";
    releases = {
      x86_64-linux = {
        package = "bladebro-linux-x64";
        hash = "${X64_LINUX_HASH}";
      };
      aarch64-linux = {
        package = "bladebro-linux-arm64";
        hash = "${AARCH64_LINUX_HASH}";
      };
    };
  };
}
EOF
}

print_summary() {
	cat <<EOF
Updated $(basename "$RESOLVED_TARGET_FILE")
  version=$RESOLVED_VERSION
  srcHash=$SRC_HASH
  x86_64-linux hash=$X64_LINUX_HASH
  aarch64-linux hash=$AARCH64_LINUX_HASH
EOF
}

main() {
	local current_version

	init_vars
	parse_update_args "$@"
	RESOLVED_TARGET_FILE="$(resolve_source_file "$TARGET_FILE")"
	get_release_metadata
	current_version="$(read_source_version "$RESOLVED_TARGET_FILE")"

	if ((REPORT)); then
		report_version bladebro "$current_version" "$RESOLVED_VERSION" semver
		return
	fi
	if ((!FORCE)) && [[ "$current_version" == "$RESOLVED_VERSION" ]] && has_current_hashes; then
		print_no_update "$current_version"
		return
	fi

	compute_hashes
	write_source_file "$RESOLVED_TARGET_FILE" render_file
	print_summary
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	if [[ ${AB_UPDATE_UNIT:-} =~ ^/nix/store/[^/]+/bin/update-unit$ ]]; then
		exec "$AB_UPDATE_UNIT" "$0" "$@"
	fi
	unit="$(realpath -s -- "$0")"
	cd -- "$(git -C "$(dirname "$unit")" rev-parse --show-toplevel)"
	exec nix run --no-write-lock-file .#update.unit -- "$unit" "$@"
fi
