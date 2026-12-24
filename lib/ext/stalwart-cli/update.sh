#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/stalwart-cli/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]
Examples:
  lib/ext/stalwart-cli/update.sh
  lib/ext/stalwart-cli/update.sh --version 1.0.6
  lib/ext/stalwart-cli/update.sh --force
  lib/ext/stalwart-cli/update.sh --file lib/ext/stalwart-cli/sources.nix
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	init_update_options
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	RELEASE_URL=""
	X64_LINUX_HASH=""
	AARCH64_LINUX_HASH=""
	X64_DARWIN_HASH=""
	AARCH64_DARWIN_HASH=""
}

has_current_hashes() {
	local hash_count

	hash_count="$(grep -oE '"sha256-[^"]+"' "$RESOLVED_TARGET_FILE" | wc -l)"
	((hash_count >= 4))
}

print_no_update() {
	local current_version="$1"

	echo "Stalwart CLI $(basename "$RESOLVED_TARGET_FILE") already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

get_release_metadata() {
	local latest_url

	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="${REQUESTED_VERSION#v}"
		RELEASE_URL="https://github.com/stalwartlabs/cli/releases/tag/v${RESOLVED_VERSION}"
		return
	fi

	latest_url="$(
		curl -fsSLI -o /dev/null -w "%{url_effective}" \
			"https://github.com/stalwartlabs/cli/releases/latest"
	)"
	[[ "$latest_url" =~ /releases/tag/v([^/]+)$ ]] || die "Could not resolve latest Stalwart CLI release URL: $latest_url"

	RESOLVED_VERSION="${BASH_REMATCH[1]}"
	RELEASE_URL="$latest_url"

	[[ -n "$RESOLVED_VERSION" ]] || die "Could not resolve latest Stalwart CLI version"
}

prefetch_artifact() {
	local target="$1"
	local hash_var="$2"
	local url hash

	url="https://github.com/stalwartlabs/cli/releases/download/v${RESOLVED_VERSION}/stalwart-cli-${target}.tar.xz"
	hash="$(prefetch_sha256 "$url")"
	printf -v "$hash_var" '%s' "$hash"
}

compute_hashes() {
	prefetch_artifact "x86_64-unknown-linux-musl" X64_LINUX_HASH
	prefetch_artifact "aarch64-unknown-linux-musl" AARCH64_LINUX_HASH
	prefetch_artifact "x86_64-apple-darwin" X64_DARWIN_HASH
	prefetch_artifact "aarch64-apple-darwin" AARCH64_DARWIN_HASH
}

render_file() {
	cat <<EOF
{
  stalwart-cli = {
    kind = "github-release";
    owner = "stalwartlabs";
    repo = "cli";
    tagPrefix = "v";
    version = "${RESOLVED_VERSION}";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-musl";
        hash = "${X64_LINUX_HASH}";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-musl";
        hash = "${AARCH64_LINUX_HASH}";
      };
      x86_64-darwin = {
        target = "x86_64-apple-darwin";
        hash = "${X64_DARWIN_HASH}";
      };
      aarch64-darwin = {
        target = "aarch64-apple-darwin";
        hash = "${AARCH64_DARWIN_HASH}";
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
  x86_64-darwin hash=$X64_DARWIN_HASH
  aarch64-darwin hash=$AARCH64_DARWIN_HASH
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
		report_version stalwart-cli "$current_version" "$RESOLVED_VERSION" numeric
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
