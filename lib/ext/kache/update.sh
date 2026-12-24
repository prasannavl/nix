#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	printf '%s\n' 'Usage: lib/ext/kache/update.sh [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]'
}

init_vars() {
	REPOSITORY_URL="https://github.com/kunobi-ninja/kache"
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	init_update_options
}

# shellcheck disable=SC2034 # AZ reads COLOR_MODE when reporting.
parse_args() {
	while (($#)); do
		case "$1" in
		--version | -v)
			[[ ${2:-} =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "$1 requires a stable version (X.Y.Z)"
			REQUESTED_VERSION="${2#v}"
			shift
			;;
		--file | -f)
			[[ -n ${2:-} ]] || die "$1 requires a path"
			TARGET_FILE="$2"
			shift
			;;
		--force) FORCE=1 ;;
		--report) REPORT=1 ;;
		--color | --ansi) COLOR_MODE=always ;;
		--color=*) COLOR_MODE="${1#*=}" ;;
		--help | -h)
			usage
			exit 0
			;;
		*) die "Unknown argument: $1" ;;
		esac
		shift
	done
	validate_color
	TARGET_FILE="$(resolve_source_file "$TARGET_FILE")"
	[[ -f "$TARGET_FILE" ]] || die "Target file not found: $TARGET_FILE"
}

latest_version() {
	local url tag
	url="$(curl -fsSLI --connect-timeout 10 --max-time 30 -o /dev/null -w '%{url_effective}' "$REPOSITORY_URL/releases/latest")"
	tag="${url#"$REPOSITORY_URL/releases/tag/v"}"
	[[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Could not resolve latest stable Kache release"
	printf '%s\n' "$tag"
}

prefetch_hash() {
	local version="$1" arch="$2" archive url record checksum filename extra
	archive="kache-${arch}-unknown-linux-musl.tar.gz"
	url="$REPOSITORY_URL/releases/download/v$version/$archive"
	record="$(curl -fsSL --connect-timeout 10 --max-time 30 "$url.sha256")"
	read -r checksum filename extra <<<"$record"
	[[ "$record" != *$'\n'* && "$checksum" =~ ^[[:xdigit:]]{64}$ && "${filename#\*}" == "$archive" && -z "$extra" ]] ||
		die "Invalid release checksum for $archive"
	local hash
	hash="$(prefetch_sha256 "$url" --expected-hash "$checksum")"
	[[ "$hash" =~ ^sha256-[A-Za-z0-9+/]{43}=$ ]] || die "Invalid archive hash for $archive"
	printf '%s\n' "$hash"
}

render_sources() {
	local version="$1" x64="$2" arm64="$3"
	cat <<EOF
{
  kache = {
    kind = "github-release";
    owner = "kunobi-ninja";
    repo = "kache";
    tagPrefix = "v";
    version = "$version";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-musl";
        hash = "$x64";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-musl";
        hash = "$arm64";
      };
    };
  };
}
EOF
}

main() {
	local pin current candidate x64 arm64
	init_vars
	parse_args "$@"
	pin="$(nix eval --json --file "$TARGET_FILE" kache)"
	current="$(jq -er '.version | strings' <<<"$pin")"
	candidate="${REQUESTED_VERSION:-$(latest_version)}"
	if ((REPORT)); then
		report_version kache "$current" "$candidate"
	elif ((!FORCE)) && [[ "$current" == "$candidate" ]] && jq -e '
		[.releases["x86_64-linux"].hash, .releases["aarch64-linux"].hash]
		| all((. // "") | test("^sha256-[A-Za-z0-9+/]{43}=$"))
	' <<<"$pin" >/dev/null; then
		printf 'Kache already at %s; skipping prefetch (use --force to recheck hashes).\n' "$current"
	else
		x64="$(prefetch_hash "$candidate" x86_64)"
		arm64="$(prefetch_hash "$candidate" aarch64)"
		write_source_file "$TARGET_FILE" render_sources "$candidate" "$x64" "$arm64"
		printf 'Updated kache: %s -> %s (%s)\n' "$current" "$candidate" "$TARGET_FILE"
	fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	if [[ ${AB_UPDATE_UNIT:-} =~ ^/nix/store/[^/]+/bin/update-unit$ ]]; then
		exec "$AB_UPDATE_UNIT" "$0" "$@"
	fi
	unit="$(realpath -s -- "$0")"
	cd -- "$(git -C "$(dirname "$unit")" rev-parse --show-toplevel)"
	exec nix run --no-write-lock-file .#update.unit -- "$unit" "$@"
fi
