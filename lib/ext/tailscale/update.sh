#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/tailscale/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]
Examples:
  lib/ext/tailscale/update.sh
  lib/ext/tailscale/update.sh --version 1.96.4
  lib/ext/tailscale/update.sh --force
  lib/ext/tailscale/update.sh --file lib/ext/tailscale/sources.nix
EOF
}

init_vars() {
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	init_update_options
	RESOLVED_TARGET_FILE=""
	RESOLVED_VERSION=""
	RELEASE_URL=""
	SRC_HASH=""
	VENDOR_HASH=""
	GO_VERSION=""
	HOLD_REASON=""
}

has_current_hashes() {
	grep -Eq '^[[:space:]]*srcHash = "sha256-[^"]+";' "$RESOLVED_TARGET_FILE" &&
		grep -Eq '^[[:space:]]*vendorHash = "sha256-[^"]+";' "$RESOLVED_TARGET_FILE" &&
		grep -Eq '^[[:space:]]*goVersion = "[^"]+";' "$RESOLVED_TARGET_FILE"
}

print_hold() {
	print_update_line "tailscale: ${1} -> ${RESOLVED_VERSION} held; ${HOLD_REASON}" "$1" "$RESOLVED_VERSION"
	echo "Update the pinned Go toolchain sources, then rerun."
}

print_no_update() {
	local current_version="$1"

	echo "Tailscale $(basename "$RESOLVED_TARGET_FILE") already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

get_release_metadata() {
	local latest_url

	if [[ -n "$REQUESTED_VERSION" ]]; then
		RESOLVED_VERSION="${REQUESTED_VERSION#v}"
		RELEASE_URL="https://github.com/tailscale/tailscale/releases/tag/v${RESOLVED_VERSION}"
		return
	fi

	latest_url="$(
		curl -fsSLI -o /dev/null -w "%{url_effective}" \
			"https://github.com/tailscale/tailscale/releases/latest"
	)"
	[[ "$latest_url" =~ /releases/tag/v([^/]+)$ ]] || die "Could not resolve latest Tailscale release URL: $latest_url"

	RESOLVED_VERSION="${BASH_REMATCH[1]}"
	RELEASE_URL="$latest_url"

	[[ -n "$RESOLVED_VERSION" ]] || die "Could not resolve latest Tailscale version"
}

fetch_go_requirement() {
	local gomod
	gomod="$(curl -fsSL "https://raw.githubusercontent.com/tailscale/tailscale/v${RESOLVED_VERSION}/go.mod")" || return 1
	awk '
		$1 == "go" && go == "" { go = $2 }
		$1 == "toolchain" && $2 != "default" && toolchain == "" {
			toolchain = $2
			sub(/^go/, "", toolchain)
		}
		END {
			if (toolchain != "") print toolchain
			else if (go != "") print go
		}
	' <<<"$gomod"
}

resolve_go_toolchain() {
	nix eval --impure --raw --file "$UNIT_DIR/update.nix" \
		--argstr repoRoot "$REPO_ROOT" --argstr goVersion "$1" goToolchainVersion 2>/dev/null
}

resolve_go_version() {
	local required available

	HOLD_REASON=""
	GO_VERSION=""

	required="$(fetch_go_requirement)" || {
		HOLD_REASON="cannot read go.mod for v${RESOLVED_VERSION}"
		return 1
	}
	if [[ -z "$required" ]]; then
		HOLD_REASON="go.mod for v${RESOLVED_VERSION} declares no Go version"
		return 1
	fi

	GO_VERSION="$required"
	available="$(resolve_go_toolchain "$required")" || {
		HOLD_REASON="cannot resolve Go ${required} from pinned toolchains"
		return 1
	}
	if [[ "$available" != "$required" ]]; then
		HOLD_REASON="Go ${required} resolved unexpectedly to ${available}"
		return 1
	fi
}

prefetch_source_hash() {
	local url

	url="https://github.com/tailscale/tailscale/archive/refs/tags/v${RESOLVED_VERSION}.tar.gz"
	SRC_HASH="$(prefetch_sha256 "$url" --unpack)"
}

# Build the package exactly as default.nix does, with a candidate source, so
# the probe and the real build can never drift apart.

compute_vendor_hash() (
	local staged
	mkdir -p "${REPO_ROOT}/tmp" || exit $?
	staged="$(mktemp --suffix=.nix "${REPO_ROOT}/tmp/update-tailscale.XXXXXX")" || exit $?
	trap 'rm -f -- "$staged"' EXIT
	VENDOR_HASH="$(fake_output_hash)" render_file >"$staged" || exit $?
	fixed_output_hash vendorHash nix --no-warn-dirty build --impure --no-link \
		--file "$UNIT_DIR/update.nix" --argstr repoRoot "$REPO_ROOT" --argstr sourceFile "$staged" package
)

render_file() {
	cat <<EOF
{
  tailscale = {
    kind = "github-release";
    owner = "tailscale";
    repo = "tailscale";
    tagPrefix = "v";
    version = "${RESOLVED_VERSION}";
    srcHash = "${SRC_HASH}";
    vendorHash = "${VENDOR_HASH}";
    goVersion = "${GO_VERSION}";
  };
}
EOF
}

print_summary() {
	cat <<EOF
Updated $(basename "$RESOLVED_TARGET_FILE")
  version=$RESOLVED_VERSION
  srcHash=$SRC_HASH
  vendorHash=$VENDOR_HASH
  go=$GO_VERSION
  releaseUrl=$RELEASE_URL
EOF
}

main() {
	local current_version hold_suffix

	init_vars
	parse_update_args "$@"
	RESOLVED_TARGET_FILE="$(resolve_source_file "$TARGET_FILE")"
	get_release_metadata
	current_version="$(read_source_version "$RESOLVED_TARGET_FILE")"
	if ((REPORT)); then
		hold_suffix=""
		if [[ "$current_version" != "$RESOLVED_VERSION" ]] && ! resolve_go_version; then
			hold_suffix=" (held: ${HOLD_REASON})"
		fi
		report_version tailscale "$current_version" "$RESOLVED_VERSION" numeric "$hold_suffix"
		return
	fi
	if ((!FORCE)) && [[ "$current_version" == "$RESOLVED_VERSION" ]] && has_current_hashes; then
		print_no_update "$current_version"
		return
	fi
	if ! resolve_go_version; then
		print_hold "$current_version"
		return
	fi

	prefetch_source_hash
	VENDOR_HASH="$(compute_vendor_hash)"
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
