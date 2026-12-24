#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/agent-workspace-linux/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]

Examples:
  lib/ext/agent-workspace-linux/update.sh
  lib/ext/agent-workspace-linux/update.sh --version 0.3.3
  lib/ext/agent-workspace-linux/update.sh --force
  lib/ext/agent-workspace-linux/update.sh --file lib/ext/agent-workspace-linux/sources.nix
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	OWNER="agent-sh"
	REPO="agent-workspace-linux"
	TAG_PREFIX="v"
	init_update_options
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	RELEASE_URL=""
	X64_LINUX_HASH=""
	AARCH64_LINUX_HASH=""
}

has_current_hashes() {
	local hash_count

	hash_count="$(grep -oE '"sha256-[^"]+"' "$RESOLVED_TARGET_FILE" | wc -l)"
	((hash_count >= 2))
}

print_no_update() {
	local current_version="$1"

	echo "agent-workspace-linux sources.nix already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

get_release_metadata() {
	local latest_url

	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="${REQUESTED_VERSION#"$TAG_PREFIX"}"
		RELEASE_URL="https://github.com/${OWNER}/${REPO}/releases/tag/${TAG_PREFIX}${RESOLVED_VERSION}"
		return
	fi

	latest_url="$(
		curl -fsSLI -o /dev/null -w "%{url_effective}" \
			"https://github.com/${OWNER}/${REPO}/releases/latest"
	)"
	[[ "$latest_url" =~ /releases/tag/${TAG_PREFIX}([^/]+)$ ]] ||
		die "Could not resolve latest agent-workspace-linux release URL: $latest_url"

	RESOLVED_VERSION="${BASH_REMATCH[1]}"
	RELEASE_URL="$latest_url"

	[[ -n "$RESOLVED_VERSION" ]] || die "Could not resolve latest agent-workspace-linux version"
}

prefetch_artifact() {
	local target="$1"
	local hash_var="$2"
	local url hash

	url="https://github.com/${OWNER}/${REPO}/releases/download/${TAG_PREFIX}${RESOLVED_VERSION}/${REPO}-${target}"
	hash="$(prefetch_sha256 "$url")"
	printf -v "$hash_var" '%s' "$hash"
}

compute_hashes() {
	prefetch_artifact "x86_64-unknown-linux-gnu" X64_LINUX_HASH
	prefetch_artifact "aarch64-unknown-linux-gnu" AARCH64_LINUX_HASH
}

render_file() {
	cat <<EOF
{
  agent-workspace-linux = {
    kind = "github-release";
    owner = "${OWNER}";
    repo = "${REPO}";
    tagPrefix = "${TAG_PREFIX}";
    version = "${RESOLVED_VERSION}";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-gnu";
        hash = "${X64_LINUX_HASH}";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-gnu";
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
  x86_64-linux hash=$X64_LINUX_HASH
  aarch64-linux hash=$AARCH64_LINUX_HASH
  releaseUrl=$RELEASE_URL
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
		report_version agent-workspace-linux "$current_version" "$RESOLVED_VERSION" semver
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
