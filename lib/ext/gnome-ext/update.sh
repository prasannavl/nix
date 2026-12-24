#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/gnome-ext/update.sh [--package NAME] [--version VERSION] [--force] [--report] [--ansi|--color=WHEN]

Updates every extension in sources.nix by default. --version requires one
selected package.
EOF
}

init_vars() {
	SOURCES_FILE="${UNIT_DIR}/sources.nix"
	REQUESTED_PACKAGE=""
	init_update_options
	CHANGED=0
	RUNTIME_DIR=""
	STAGING_DIR=""
	PACKAGES=()
	declare -gA UUIDS VERSIONS HASHES
}

# shellcheck disable=SC2034 # AZ reads COLOR_MODE when reporting.
parse_args() {
	while [[ $# -gt 0 ]]; do
		case "$1" in
		--package | -p)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_PACKAGE="$2"
			shift 2
			;;
		--version | -v)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_VERSION="$2"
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
}

load_sources() {
	local sources_json package

	sources_json="$(nix eval --json --file "$SOURCES_FILE")"
	mapfile -t PACKAGES < <(jq -er 'keys[]' <<<"$sources_json")
	for package in "${PACKAGES[@]}"; do
		UUIDS[$package]="$(jq -er --arg package "$package" '.[$package].uuid' <<<"$sources_json")"
		VERSIONS[$package]="$(jq -er --arg package "$package" '.[$package].version' <<<"$sources_json")"
		HASHES[$package]="$(jq -er --arg package "$package" '.[$package].hash' <<<"$sources_json")"
	done
}

validate_options() {
	validate_color
	if [[ -n "$REQUESTED_PACKAGE" ]] && [[ -z "${VERSIONS[$REQUESTED_PACKAGE]:-}" ]]; then
		die "Unknown GNOME extension package: $REQUESTED_PACKAGE"
	fi
	if [[ -n "$REQUESTED_VERSION" && -z "$REQUESTED_PACKAGE" ]]; then
		die "--version requires exactly one --package"
	fi
}

latest_version() {
	local package="$1"
	local info

	if [[ -n "$REQUESTED_VERSION" ]]; then
		echo "$REQUESTED_VERSION"
		return
	fi
	info="$(curl -fsSL "https://extensions.gnome.org/extension-info/?uuid=${UUIDS[$package]}")"
	jq -er '.shell_version_map | to_entries | map(.value.version) | max' <<<"$info"
}

archive_url() {
	local package="$1"
	local version="$2"
	local extension_data_uuid="${UUIDS[$package]//@/}"

	echo "https://extensions.gnome.org/extension-data/${extension_data_uuid}.v${version}.shell-extension.zip"
}

update_package() {
	local package="$1"
	local current latest url hash

	current="${VERSIONS[$package]}"
	latest="$(latest_version "$package")"
	if ((REPORT)); then
		report_version "$package" "$current" "$latest"
		return
	fi
	if [[ "$current" == "$latest" ]] && ((!FORCE)); then
		echo "${package} already at ${current}; skipping prefetch."
		return
	fi

	url="$(archive_url "$package" "$latest")"
	curl -fsI "$url" >/dev/null || die "Extension archive not found: $url"
	hash="$(prefetch_sha256 "$url" --unpack)"
	VERSIONS[$package]="$latest"
	HASHES[$package]="$hash"
	CHANGED=1
	print_update_line "${package}: ${current} -> ${latest}"
}

render_sources() {
	local package

	echo "{"
	for package in "${PACKAGES[@]}"; do
		cat <<EOF
  ${package} = {
    kind = "gnome-extension";
    uuid = "${UUIDS[$package]}";
    version = "${VERSIONS[$package]}";
    hash = "${HASHES[$package]}";
  };

EOF
	done
	echo "}"
}

validate_staged_packages() {
	local package

	for package in "${PACKAGES[@]}"; do
		[[ -n "$REQUESTED_PACKAGE" && "$package" != "$REQUESTED_PACKAGE" ]] && continue
		build_staged_package "$STAGING_DIR/$package.nix" >/dev/null
	done
}

init_staging() {
	mkdir -p "${REPO_ROOT}/tmp"
	RUNTIME_DIR="$(mktemp -d "${REPO_ROOT}/tmp/update-gnome-ext.XXXXXX")"
	STAGING_DIR="${RUNTIME_DIR}/gnome-ext"
	cp -R "$UNIT_DIR" "$STAGING_DIR"
}

cleanup() {
	if [[ -n "${RUNTIME_DIR:-}" && -d "$RUNTIME_DIR" ]]; then
		find "$RUNTIME_DIR" -depth -delete
	fi
}

main() {
	local package
	init_vars
	parse_args "$@"
	load_sources
	validate_options
	if ((!REPORT)); then
		init_staging
		trap cleanup EXIT
	fi

	for package in "${PACKAGES[@]}"; do
		[[ -n "$REQUESTED_PACKAGE" && "$package" != "$REQUESTED_PACKAGE" ]] && continue
		update_package "$package"
	done
	if ((CHANGED)); then
		write_source_file "$STAGING_DIR/sources.nix" render_sources
		validate_staged_packages
		mv "${STAGING_DIR}/sources.nix" "$SOURCES_FILE"
	elif ((!REPORT)); then
		echo "No GNOME extension updates."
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
