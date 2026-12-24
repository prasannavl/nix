#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: lib/ext/nvidia/update.sh [--branch BRANCH] [--version VERSION] [--file PATH] [--force] [--report] [--ansi|--color=WHEN]

Branches (default: the branch recorded in the target file, else production):
  production   Latest Production Branch Version
  new-feature  Latest New Feature Branch Version
  beta         Latest Beta Version

Examples:
  lib/ext/nvidia/update.sh
  lib/ext/nvidia/update.sh --branch new-feature
  lib/ext/nvidia/update.sh --version 580.126.09
  lib/ext/nvidia/update.sh --version 595.112.13 --settings-version 595.112.07
  lib/ext/nvidia/update.sh --force
  lib/ext/nvidia/update.sh --file lib/ext/nvidia/sources.nix
EOF
}

init_vars() {
	BASE_INDEX_URL="https://us.download.nvidia.com/XFree86/Linux-x86_64/"
	# Same lookup used by NVIDIA's PB/NFB/BETA archive.
	DRIVER_LOOKUP_URL="https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&psid=120&lid=1&isWHQL=0&numberOfResults=25&sort1=1&languageCode=1033&osID=12&pfid=985"
	TARGET_FILE="${UNIT_DIR}/sources.nix"
	BRANCH=""
	REQUESTED_BRANCH=""
	init_update_options
	REQUESTED_SETTINGS_VERSION=""
	REQUESTED_PERSISTENCED_VERSION=""
	SETTINGS_VERSION=""
	PERSISTENCED_VERSION=""
	RUNFILE_URL=""
	OPEN_URL=""
	SETTINGS_URL=""
	PERSISTENCED_URL=""
	OPEN_RELEASE_NOTES_URL=""
	SETTINGS_RELEASE_NOTES_URL=""
	PERSISTENCED_RELEASE_NOTES_URL=""
	SHA256_64BIT=""
	OPEN_SHA256=""
	SETTINGS_SHA256=""
	PERSISTENCED_SHA256=""
	PROBE_CODE=""
	AUX_VERSION=""
	declare -gA ARTIFACT_STATUS=()
	declare -ga MISSING_ARTIFACTS=()
}

# shellcheck disable=SC2034 # AZ reads COLOR_MODE when reporting.
parse_args() {
	while [[ $# -gt 0 ]]; do
		case "$1" in
		--branch | -b)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_BRANCH="$2"
			shift 2
			;;
		--version | -v)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_VERSION="$2"
			shift 2
			;;
		--settings-version)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_SETTINGS_VERSION="$2"
			shift 2
			;;
		--persistenced-version)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_PERSISTENCED_VERSION="$2"
			shift 2
			;;
		--file | -f)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			TARGET_FILE="$2"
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
		--ansi)
			COLOR_MODE="always"
			shift
			;;
		--color)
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
			if [[ -f "$1" ]]; then
				TARGET_FILE="$1"
			else
				REQUESTED_VERSION="$1"
			fi
			shift
			;;
		esac
	done
}

get_recorded_branch() {
	[[ -f "$TARGET_FILE" ]] || return 0
	sed -nE 's/^[[:space:]]*branch = "([^"]+)";.*/\1/p' "$TARGET_FILE" | head -n1
}

normalize_branch() {
	case "$1" in
	production | prod) echo "production" ;;
	new-feature | new_feature | nfb) echo "new-feature" ;;
	beta) echo "beta" ;;
	*) die "--branch must be one of: production, new-feature, beta" ;;
	esac
}

resolve_branch() {
	local branch="$REQUESTED_BRANCH"

	[[ -n "$branch" ]] || branch="$(get_recorded_branch)"
	[[ -n "$branch" ]] || branch="production"
	BRANCH="$(normalize_branch "$branch")"
}

parse_lookup_branch_version() {
	local branch="$1"

	# Entries are newest first; flags identify PB/NFB/BETA.
	jq -r --arg branch "$branch" '
		[.IDS[].downloadInfo | select(
			if $branch == "production" then .IsRecommended == "1"
			elif $branch == "new-feature" then .IsRecommended != "1" and .IsFeaturePreview == "1"
			else .IsRecommended != "1" and .IsFeaturePreview != "1" and .IsBeta == "1"
			end
		)] | .[0].DisplayVersion // empty
	'
}

get_version() {
	local version

	if [[ -n "$REQUESTED_VERSION" ]]; then
		echo "$REQUESTED_VERSION"
		return
	fi

	version="$(curl -fsSL "$DRIVER_LOOKUP_URL" | parse_lookup_branch_version "$BRANCH")"
	[[ -n "$version" ]] || die "Could not resolve the latest ${BRANCH} driver version from the NVIDIA driver lookup service"
	echo "$version"
}

print_report() {
	local current_version="$1"
	local latest_version="$2"
	local label="nvidia"

	[[ "$BRANCH" == "production" ]] || label="nvidia/${BRANCH}"
	if [[ "$current_version" == "$latest_version" ]]; then
		echo "- ${label}: ${current_version} [latest]"
	else
		print_update_line "${label}: ${current_version} -> ${latest_version}" "$current_version" "$latest_version"
	fi
}

print_no_update() {
	local current_version="$1"

	echo "NVIDIA $(basename "$TARGET_FILE") already at ${current_version}; skipping prefetch."
	echo "Use --force to recompute hashes for the pinned version."
}

build_urls() {
	local version="$1"
	RUNFILE_URL="${BASE_INDEX_URL}${version}/NVIDIA-Linux-x86_64-${version}.run"
	OPEN_URL="https://github.com/NVIDIA/open-gpu-kernel-modules/archive/${version}.tar.gz"
	SETTINGS_URL="https://github.com/NVIDIA/nvidia-settings/archive/${SETTINGS_VERSION:-$version}.tar.gz"
	PERSISTENCED_URL="https://github.com/NVIDIA/nvidia-persistenced/archive/${PERSISTENCED_VERSION:-$version}.tar.gz"
}

# Aux repos (nvidia-settings, nvidia-persistenced) tag independently and often
# lag the driver tag. Probes are cached so tag resolution and the artifact check
# share them.
artifact_status() {
	local url="${1:-}"

	[[ -n "$url" ]] || return 1
	if [[ -z "${ARTIFACT_STATUS[$url]:-}" ]]; then
		# GitHub can redirect to a missing archive; check the final response.
		PROBE_CODE="$(curl -sSIL --max-time 20 -o /dev/null -w '%{http_code}' "$url")" || return 1
		[[ -n "$PROBE_CODE" ]] || return 1
		ARTIFACT_STATUS[$url]="$PROBE_CODE"
	fi
	PROBE_CODE="${ARTIFACT_STATUS[$url]}"
}

latest_tag_at_or_below() {
	local repo="$1" wanted="$2" tag
	curl -fsSL "https://api.github.com/repos/NVIDIA/${repo}/tags?per_page=100" |
		jq -r '.[].name' | grep -E '^[0-9]+(\.[0-9]+)+$' | sort -Vr |
		while read -r tag; do
			if [[ "$(printf '%s\n%s\n' "$tag" "$wanted" | sort -V | head -n1)" == "$tag" ]]; then
				echo "$tag"
				return
			fi
		done
}

# Sets AUX_VERSION to the requested version, the driver tag when it exists, or
# the highest tag at or below it.
resolve_aux_version() {
	local repo="$1" requested="$2" wanted="$3" resolved

	AUX_VERSION="$wanted"
	if [[ -n "$requested" ]]; then
		AUX_VERSION="$requested"
		return 0
	fi
	# Probe failures are reported by the artifact check, not here.
	artifact_status "https://github.com/NVIDIA/${repo}/archive/${wanted}.tar.gz" || return 0
	case "$PROBE_CODE" in
	2[0-9][0-9]) return 0 ;;
	404 | 410) ;;
	*) return 0 ;;
	esac
	if resolved="$(latest_tag_at_or_below "$repo" "$wanted")" && [[ -n "$resolved" ]]; then
		echo "note: ${repo} has no ${wanted} tag; pinning ${resolved}" >&2
		AUX_VERSION="$resolved"
	fi
}

resolve_aux_versions() {
	resolve_aux_version nvidia-settings "$REQUESTED_SETTINGS_VERSION" "$1"
	SETTINGS_VERSION="$AUX_VERSION"
	resolve_aux_version nvidia-persistenced "$REQUESTED_PERSISTENCED_VERSION" "$1"
	PERSISTENCED_VERSION="$AUX_VERSION"
}

# Write or drop `settingsVersion`/`persistencedVersion` so the file only carries
# them when they diverge from the driver version.
set_aux_version_line() {
	local file="$1" field="$2" actual="$3" driver="$4"

	if [[ "$actual" == "$driver" ]]; then
		sed -E -i "/^[[:space:]]*${field} = /d" "$file"
	elif grep -qE "^[[:space:]]*${field} = " "$file"; then
		sed -E -i "s#(^[[:space:]]*${field} = \").*(\";)#\\1${actual}\\2#" "$file"
	else
		sed -E -i "s#^([[:space:]]*)(version = \")#\\1${field} = \"${actual}\";\n\\1\\2#" "$file"
	fi
}

set_optional_url() {
	local target_var="$1"
	local url="$2"

	if curl -fsI "$url" >/dev/null 2>&1; then
		printf -v "$target_var" '%s' "$url"
	fi
}

check_artifact() {
	local version="$1" url="$2"

	artifact_status "$url" || die "Could not check NVIDIA ${version} artifact: $url"
	case "$PROBE_CODE" in
	2[0-9][0-9]) ;;
	404 | 410) MISSING_ARTIFACTS+=("HTTP $PROBE_CODE: $url") ;;
	*) die "Could not check NVIDIA ${version} artifact (HTTP $PROBE_CODE): $url" ;;
	esac
}

check_artifacts() {
	local current_version="$1" selected_version="$2"

	build_urls "$selected_version"
	check_artifact "$selected_version" "$RUNFILE_URL"
	check_artifact "$selected_version" "$OPEN_URL"
	# Aux repos tag independently: pin the driver tag when present, else the
	# nearest tag below it. Probes are cached, so no artifact is fetched twice.
	resolve_aux_versions "$selected_version"
	build_urls "$selected_version"
	check_artifact "$selected_version" "$SETTINGS_URL"
	check_artifact "$selected_version" "$PERSISTENCED_URL"

	if ((${#MISSING_ARTIFACTS[@]})); then
		printf 'NVIDIA %s is missing required artifacts:\n' "$selected_version" >&2
		printf '  %s\n' "${MISSING_ARTIFACTS[@]}" >&2
		if ((FORCE)) || [[ -n "$REQUESTED_VERSION" || -n "$REQUESTED_BRANCH" ]]; then
			die "Cannot use the explicitly requested NVIDIA release."
		fi
		printf 'Incomplete NVIDIA release; keeping %s.\n' "$current_version" >&2
		return 1
	fi
}

resolve_release_notes_urls() {
	local version="$1"

	set_optional_url OPEN_RELEASE_NOTES_URL "https://github.com/NVIDIA/open-gpu-kernel-modules/releases/tag/${version}"
	set_optional_url SETTINGS_RELEASE_NOTES_URL "https://github.com/NVIDIA/nvidia-settings/releases/tag/${SETTINGS_VERSION:-$version}"
	set_optional_url PERSISTENCED_RELEASE_NOTES_URL "https://github.com/NVIDIA/nvidia-persistenced/releases/tag/${PERSISTENCED_VERSION:-$version}"
}

prefetch_hash() {
	local url="$1"
	shift
	prefetch_sha256 "$url" "$@"
}

compute_hashes() {
	SHA256_64BIT="$(prefetch_hash "$RUNFILE_URL")"
	OPEN_SHA256="$(prefetch_hash "$OPEN_URL" --unpack)"
	SETTINGS_SHA256="$(prefetch_hash "$SETTINGS_URL" --unpack)"
	PERSISTENCED_SHA256="$(prefetch_hash "$PERSISTENCED_URL" --unpack)"
}

update_file() (
	local version="$1"
	local tmp_file

	tmp_file="$(mktemp --suffix=.nix "$(dirname "$TARGET_FILE")/.sources.XXXXXX")"
	trap 'rm -f -- "$tmp_file"' EXIT
	cp "$TARGET_FILE" "$tmp_file"
	sed -E -i \
		-e "s#(^[[:space:]]*version = \").*(\";)#\\1${version}\\2#" \
		-e "s#(^[[:space:]]*sha256_64bit = \").*(\";)#\\1${SHA256_64BIT}\\2#" \
		-e "s#(^[[:space:]]*openSha256 = \").*(\";)#\\1${OPEN_SHA256}\\2#" \
		-e "s#(^[[:space:]]*settingsSha256 = \").*(\";)#\\1${SETTINGS_SHA256}\\2#" \
		-e "s|(^[[:space:]]*persistencedSha256 = )[^;]+(;[[:space:]]*(\\#.*)?)|\\1\"${PERSISTENCED_SHA256}\"\\2|" \
		"$tmp_file"
	if grep -qE '^[[:space:]]*branch = "' "$tmp_file"; then
		sed -E -i "s#(^[[:space:]]*branch = \").*(\";)#\\1${BRANCH}\\2#" "$tmp_file"
	else
		sed -E -i "s#^([[:space:]]*)(version = \")#\\1branch = \"${BRANCH}\";\n\\1\\2#" "$tmp_file"
	fi
	set_aux_version_line "$tmp_file" settingsVersion "$SETTINGS_VERSION" "$version"
	set_aux_version_line "$tmp_file" persistencedVersion "$PERSISTENCED_VERSION" "$version"
	alejandra "$tmp_file" >/dev/null
	chmod 0644 "$tmp_file"
	mv -T -- "$tmp_file" "$TARGET_FILE"
)

print_summary() {
	local version="$1"

	echo "Updated $(basename "$TARGET_FILE")"
	echo "  branch=$BRANCH"
	echo "  version=$version"
	echo "  sha256_64bit=$SHA256_64BIT"
	echo "  openSha256=$OPEN_SHA256"
	echo "  settingsVersion=$SETTINGS_VERSION settingsSha256=$SETTINGS_SHA256"
	echo "  persistencedVersion=$PERSISTENCED_VERSION persistencedSha256=$PERSISTENCED_SHA256"
	[[ -n "$OPEN_RELEASE_NOTES_URL" ]] && echo "  openReleaseNotesUrl=$OPEN_RELEASE_NOTES_URL"
	[[ -n "$SETTINGS_RELEASE_NOTES_URL" ]] && echo "  settingsReleaseNotesUrl=$SETTINGS_RELEASE_NOTES_URL"
	[[ -n "$PERSISTENCED_RELEASE_NOTES_URL" ]] && echo "  persistencedReleaseNotesUrl=$PERSISTENCED_RELEASE_NOTES_URL"
	return 0
}

main() {
	local current_version selected_version

	init_vars
	parse_args "$@"
	resolve_branch

	current_version="$(read_source_version "$TARGET_FILE")"
	selected_version="$(get_version)"
	if ((REPORT)) && [[ -n "$REQUESTED_VERSION" ]]; then
		print_report "$current_version" "$selected_version"
		return
	fi
	if ((!FORCE)) && [[ "$current_version" == "$selected_version" ]]; then
		if ((REPORT)); then
			print_report "$current_version" "$selected_version"
		else
			print_no_update "$current_version"
		fi
		return
	fi

	check_artifacts "$current_version" "$selected_version" || return 0
	if ((REPORT)); then
		print_report "$current_version" "$selected_version"
		return
	fi

	resolve_release_notes_urls "$selected_version"
	compute_hashes
	update_file "$selected_version"
	print_summary "$selected_version"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	if [[ ${AB_UPDATE_UNIT:-} =~ ^/nix/store/[^/]+/bin/update-unit$ ]]; then
		exec "$AB_UPDATE_UNIT" "$0" "$@"
	fi
	unit="$(realpath -s -- "$0")"
	cd -- "$(git -C "$(dirname "$unit")" rev-parse --show-toplevel)"
	exec nix run --no-write-lock-file .#update.unit -- "$unit" "$@"
fi
