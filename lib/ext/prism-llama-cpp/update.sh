#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/prism-llama-cpp/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]
Examples:
  lib/ext/prism-llama-cpp/update.sh
  lib/ext/prism-llama-cpp/update.sh --version prism-b10709-9a9394a
  lib/ext/prism-llama-cpp/update.sh --force
  lib/ext/prism-llama-cpp/update.sh --file lib/ext/prism-llama-cpp/sources.nix
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	init_update_options
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	RELEASE_URL=""
	ROCM_HASH=""
	CUDA_HASH=""
}

has_current_hashes() {
	local hash_count

	hash_count="$(grep -oE '"sha256-[^"]+"' "$RESOLVED_TARGET_FILE" | wc -l)"
	((hash_count >= 2))
}

print_no_update() {
	local current_version="$1"

	echo "prism-llama-cpp $(basename "$RESOLVED_TARGET_FILE") already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

github_api() {
	local url="$1"
	local token="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
	local -a curl_args=(
		-fsSL
		--header "Accept: application/vnd.github+json"
		--header "X-GitHub-Api-Version: 2022-11-28"
		--user-agent "abird-prism-llama-cpp-updater"
	)

	if [[ -n "$token" ]]; then
		[[ "$token" != *[$' \t\r\n']* ]] || die "GITHUB_TOKEN and GH_TOKEN must not contain whitespace"
		curl_args+=(--header "Authorization: Bearer ${token}")
	fi

	curl "${curl_args[@]}" "$url"
}

get_release_metadata() {
	local tag

	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="${REQUESTED_VERSION#v}"
		RELEASE_URL="https://github.com/PrismML-Eng/llama.cpp/releases/tag/${RESOLVED_VERSION}"
		return
	fi

	# The fork publishes rolling prism-<upstream-build>-<commit> tags without a
	# comparable version ordering, so take the most recent release carrying the
	# fork prefix (the GitHub releases list is newest first).
	if ! tag="$(
		github_api "https://api.github.com/repos/PrismML-Eng/llama.cpp/releases?per_page=50" |
			jq -er '[.[].tag_name | select(startswith("prism-"))][0]'
	)"; then
		die "Could not resolve latest PrismML llama.cpp release tag"
	fi

	RESOLVED_VERSION="$tag"
	RELEASE_URL="https://github.com/PrismML-Eng/llama.cpp/releases/tag/${tag}"
}

prefetch_artifact() {
	local target="$1"
	local hash_var="$2"
	local url hash

	url="https://github.com/PrismML-Eng/llama.cpp/releases/download/${RESOLVED_VERSION}/llama-${RESOLVED_VERSION}-${target}.tar.gz"
	hash="$(prefetch_sha256 "$url")"
	printf -v "$hash_var" '%s' "$hash"
}

compute_hashes() {
	prefetch_artifact "bin-ubuntu-rocm-7.2-x64" ROCM_HASH
	prefetch_artifact "bin-linux-cuda-12.8-x64" CUDA_HASH
}

render_file() {
	cat <<EOF
{
  prism-llama-cpp = {
    kind = "github-release";
    owner = "PrismML-Eng";
    repo = "llama.cpp";
    tagPrefix = "";
    # PrismML's rolling fork branch tag: the fork name plus the upstream
    # llama.cpp build it was cut from (b10709) and the fork commit prefix.
    version = "${RESOLVED_VERSION}";
    # Release archives are flat directories of llama-server plus its shared
    # libraries, all linked with RUNPATH \$ORIGIN. They are bind-mounted over a
    # container's /app rather than patched, so only the archive is pinned.
    assets = {
      rocm = {
        target = "bin-ubuntu-rocm-7.2-x64";
        hash = "${ROCM_HASH}";
      };
      cuda = {
        target = "bin-linux-cuda-12.8-x64";
        hash = "${CUDA_HASH}";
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
  rocm hash=$ROCM_HASH
  cuda hash=$CUDA_HASH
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
		report_version prism-llama-cpp "$current_version" "$RESOLVED_VERSION" plain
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
