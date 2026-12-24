#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/tuicr/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]

Examples:
  lib/ext/tuicr/update.sh
  lib/ext/tuicr/update.sh --version 0.27.0
  lib/ext/tuicr/update.sh --force
  lib/ext/tuicr/update.sh --report
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	OWNER="agavra"
	REPO="tuicr"
	TAG_PREFIX="v"
	init_update_options
	RUNTIME_DIR=""
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	RESOLVED_TAG=""
	RESOLVED_REV=""
	RESOLVED_HASH=""
	RESOLVED_CARGO_HASH=""
}

github_json() {
	local path="$1"
	local -a curl_args=(
		-fsSL
		-H "Accept: application/vnd.github+json"
		-H "X-GitHub-Api-Version: 2022-11-28"
	)

	if [[ -n "${GITHUB_TOKEN:-}" ]]; then
		curl_args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
	fi

	curl "${curl_args[@]}" "https://api.github.com/repos/${OWNER}/${REPO}/${path}"
}

has_current_hashes() {
	local hash_count

	hash_count="$(grep -oE '"sha256-[^"]+"' "$RESOLVED_TARGET_FILE" | wc -l)"
	((hash_count >= 2))
}

print_no_update() {
	local current_version="$1"

	echo "tuicr sources.nix already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute the pin."
}

get_release_metadata() {
	local name

	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="${REQUESTED_VERSION#"$TAG_PREFIX"}"
		RESOLVED_TAG="${TAG_PREFIX}${RESOLVED_VERSION}"
		return
	fi

	name="$(github_json "releases/latest" | jq -er '.tag_name')"
	[[ -n "$name" ]] || die "Could not resolve the latest tuicr release"
	RESOLVED_TAG="$name"
	RESOLVED_VERSION="${name#"$TAG_PREFIX"}"
}

resolve_revision() {
	local tag_object type

	tag_object="$(github_json "git/ref/tags/${RESOLVED_TAG}")"
	type="$(jq -er '.object.type' <<<"$tag_object")"
	if [[ "$type" == "tag" ]]; then
		RESOLVED_REV="$(jq -er '.object.sha' <<<"$tag_object")"
		RESOLVED_REV="$(github_json "git/tags/${RESOLVED_REV}" | jq -er '.object.sha')"
	else
		RESOLVED_REV="$(jq -er '.object.sha' <<<"$tag_object")"
	fi
	[[ "$RESOLVED_REV" =~ ^[0-9a-f]{40}$ ]] || die "Could not resolve a commit for ${RESOLVED_TAG}"
}

prefetch_hash() {
	prefetch_sha256 "https://github.com/${OWNER}/${REPO}/archive/${RESOLVED_REV}.tar.gz" --unpack
}

render_sources() {
	local cargo_hash="$1"

	cat <<EOF
{
  tuicr = {
    kind = "github-tags";
    owner = "${OWNER}";
    repo = "${REPO}";
    tagPrefix = "${TAG_PREFIX}";
    version = "${RESOLVED_VERSION}";
    rev = "${RESOLVED_REV}";
    hash = "${RESOLVED_HASH}";
    cargoHash = "${cargo_hash}";
  };
}
EOF
}

# cargoHash is the fixed-output hash of the vendored crate tree. Derive it by
# building a staged copy of the unit with a placeholder hash and reading the
# mismatch from the repository nixpkgs, so it matches the flake build.
compute_cargo_hash() {
	local staging="${RUNTIME_DIR}/cargo-staging"

	mkdir -p "$staging"
	cp "${UNIT_DIR}/default.nix" "$staging/default.nix"
	render_sources "$(fake_output_hash)" >"$staging/sources.nix"
	fixed_output_hash "cargoHash for tuicr" build_staged_package "$staging"
}

print_summary() {
	cat <<EOF
Updated $(basename "$RESOLVED_TARGET_FILE")
  version=$RESOLVED_VERSION
  rev=$RESOLVED_REV
  hash=$RESOLVED_HASH
  cargoHash=$RESOLVED_CARGO_HASH
  tag=$RESOLVED_TAG
EOF
}

cleanup() {
	if [[ -n "${RUNTIME_DIR:-}" && -d "$RUNTIME_DIR" ]]; then
		find "$RUNTIME_DIR" -depth -delete
	fi
}

main() {
	local current_version

	init_vars
	parse_update_args "$@"
	RESOLVED_TARGET_FILE="$(resolve_source_file "$TARGET_FILE")"
	get_release_metadata
	current_version="$(read_source_version "$RESOLVED_TARGET_FILE")"

	if ((REPORT)); then
		report_version tuicr "$current_version" "$RESOLVED_VERSION"
		return
	fi
	if ((!FORCE)) && [[ "$current_version" == "$RESOLVED_VERSION" ]] && has_current_hashes; then
		print_no_update "$current_version"
		return
	fi

	mkdir -p "${REPO_ROOT}/tmp"
	RUNTIME_DIR="$(mktemp -d "${REPO_ROOT}/tmp/update-tuicr.XXXXXX")"
	trap cleanup EXIT

	resolve_revision
	RESOLVED_HASH="$(prefetch_hash)"
	RESOLVED_CARGO_HASH="$(compute_cargo_hash)"
	write_source_file "$RESOLVED_TARGET_FILE" render_sources "$RESOLVED_CARGO_HASH"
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
