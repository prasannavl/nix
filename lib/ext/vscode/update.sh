#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/vscode/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]
Examples:
  lib/ext/vscode/update.sh
  lib/ext/vscode/update.sh --version 1.112.0
  lib/ext/vscode/update.sh --force
  lib/ext/vscode/update.sh --file lib/ext/vscode/sources.nix
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	init_update_options
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	RESOLVED_REV=""
	RELEASE_NOTES_URL=""
	X64_SRC_NAME=""
	X64_SRC_HASH=""
	ARM64_SRC_NAME=""
	ARM64_SRC_HASH=""
	DARWIN_ARM64_SRC_NAME=""
	DARWIN_ARM64_SRC_HASH=""
	X64_SERVER_NAME=""
	X64_SERVER_HASH=""
	ARM64_SERVER_NAME=""
	ARM64_SERVER_HASH=""
	DARWIN_ARM64_SERVER_NAME=""
	DARWIN_ARM64_SERVER_HASH=""
}

has_current_hashes() {
	local hash_count

	hash_count="$(grep -oE '"sha256-[^"]+"' "$RESOLVED_TARGET_FILE" | wc -l)"
	((hash_count >= 6))
}

print_no_update() {
	local current_version="$1"

	echo "VS Code $(basename "$RESOLVED_TARGET_FILE") already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

get_release_metadata() {
	local release_key releases commits version_index

	release_key="${REQUESTED_VERSION#v}"
	releases="$(curl -fsSL "https://update.code.visualstudio.com/api/releases/stable")"
	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="$release_key"
		version_index="$(jq -er --arg version "$RESOLVED_VERSION" 'index($version)' <<<"$releases")"
	else
		RESOLVED_VERSION="$(jq -er '.[0]' <<<"$releases")"
		version_index=0
	fi

	commits="$(curl -fsSL "https://update.code.visualstudio.com/api/commits/stable/linux-x64")"
	RESOLVED_REV="$(jq -er --argjson index "$version_index" '.[$index]' <<<"$commits")"
	RELEASE_NOTES_URL=""
	[[ -n "$RESOLVED_VERSION" ]] || die "Could not resolve VS Code version"
	[[ -n "$RESOLVED_REV" ]] || die "Could not resolve VS Code revision"
}

resolve_release_notes_url() {
	local major
	local minor
	local candidate

	if [[ -n "$RELEASE_NOTES_URL" ]]; then
		return
	fi

	IFS=. read -r major minor _ <<<"$RESOLVED_VERSION"
	[[ -n "$major" ]] || return
	[[ -n "$minor" ]] || return

	candidate="https://code.visualstudio.com/updates/v${major}_${minor}"
	if curl -fsI "$candidate" >/dev/null 2>&1; then
		RELEASE_NOTES_URL="$candidate"
	fi
}

prefetch_artifact() {
	local platform="$1"
	local name_var="$2"
	local hash_var="$3"
	local headers
	local location
	local sha256_hex
	local sri

	headers="$(curl -fsSI "https://update.code.visualstudio.com/commit:${RESOLVED_REV}/${platform}/stable")"
	location="$(awk 'BEGIN{IGNORECASE=1} /^location:/ {sub(/\r$/, "", $2); print $2}' <<<"$headers")"
	sha256_hex="$(awk 'BEGIN{IGNORECASE=1} /^x-sha256:/ {sub(/\r$/, "", $2); print $2}' <<<"$headers")"

	[[ -n "$location" ]] || die "Missing location header for ${platform}"
	[[ -n "$sha256_hex" ]] || die "Missing x-sha256 header for ${platform}"

	sri="$(nix hash convert --hash-algo sha256 --to sri "$sha256_hex")"

	printf -v "$name_var" '%s' "$(basename "$location")"
	printf -v "$hash_var" '%s' "$sri"
}

compute_hashes() {
	prefetch_artifact "linux-x64" X64_SRC_NAME X64_SRC_HASH
	prefetch_artifact "linux-arm64" ARM64_SRC_NAME ARM64_SRC_HASH
	prefetch_artifact "darwin-arm64" DARWIN_ARM64_SRC_NAME DARWIN_ARM64_SRC_HASH

	prefetch_artifact "server-linux-x64" X64_SERVER_NAME X64_SERVER_HASH
	prefetch_artifact "server-linux-arm64" ARM64_SERVER_NAME ARM64_SERVER_HASH
	prefetch_artifact "server-darwin-arm64" DARWIN_ARM64_SERVER_NAME DARWIN_ARM64_SERVER_HASH
}

render_file() {
	cat <<EOF
{
  vscode = {
    kind = "vscode-stable";
    version = "${RESOLVED_VERSION}";
    rev = "${RESOLVED_REV}";
    srcNames = {
      x86_64-linux = "${X64_SRC_NAME}";
      aarch64-linux = "${ARM64_SRC_NAME}";
      aarch64-darwin = "${DARWIN_ARM64_SRC_NAME}";
    };
    srcHashes = {
      x86_64-linux = "${X64_SRC_HASH}";
      aarch64-linux = "${ARM64_SRC_HASH}";
      aarch64-darwin = "${DARWIN_ARM64_SRC_HASH}";
    };
    serverHashes = {
      x86_64-linux = "${X64_SERVER_HASH}";
      aarch64-linux = "${ARM64_SERVER_HASH}";
      aarch64-darwin = "${DARWIN_ARM64_SERVER_HASH}";
    };
  };
}
EOF
}

print_summary() {
	cat <<EOF
Updated $(basename "$RESOLVED_TARGET_FILE")
  version=$RESOLVED_VERSION
  rev=$RESOLVED_REV
EOF

	if [[ -n "$RELEASE_NOTES_URL" ]]; then
		cat <<EOF
  releaseNotesUrl=$RELEASE_NOTES_URL
EOF
	fi

	cat <<EOF
  x86_64-linux app name=$X64_SRC_NAME
  x86_64-linux app hash=$X64_SRC_HASH
  aarch64-linux app name=$ARM64_SRC_NAME
  aarch64-linux app hash=$ARM64_SRC_HASH
  aarch64-darwin app name=$DARWIN_ARM64_SRC_NAME
  aarch64-darwin app hash=$DARWIN_ARM64_SRC_HASH
  x86_64-linux server name=$X64_SERVER_NAME
  x86_64-linux server hash=$X64_SERVER_HASH
  aarch64-linux server name=$ARM64_SERVER_NAME
  aarch64-linux server hash=$ARM64_SERVER_HASH
  aarch64-darwin server name=$DARWIN_ARM64_SERVER_NAME
  aarch64-darwin server hash=$DARWIN_ARM64_SERVER_HASH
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
		report_version vscode "$current_version" "$RESOLVED_VERSION" numeric
		return
	fi
	if ((!FORCE)) && [[ "$current_version" == "$RESOLVED_VERSION" ]] && has_current_hashes; then
		print_no_update "$current_version"
		return
	fi

	resolve_release_notes_url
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
