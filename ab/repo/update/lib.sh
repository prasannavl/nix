#!/usr/bin/env bash
# Shared maintenance primitives; upstream discovery and source records stay local.
# shellcheck disable=SC2034 # Shared option and checkout state is read by callers.

die() {
	printf '%s\n' "$*" >&2
	exit 1
}

update_support_dir() {
	cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P
}

# Serialize a checkout as data, never a bare path or hand-built flake URL.
update_checkout_ref() {
	[[ -e "$1/.git" && -f "$1/flake.nix" ]] || die "Expected a Git checkout: $1"
	UPDATE_SOURCE_ROOT="$1" nix eval --impure --raw --expr 'builtins.flakeRefToString {type = "git"; url = builtins.getEnv "UPDATE_SOURCE_ROOT";}'
}

# Existing per-unit guards also let offline fixtures supply their own tools.
# Additional Nix packages precede --; the original script arguments follow it.
update_runtime_shell() {
	local root="$1" script="$2" guard="$3" ref
	shift 3
	local -a packages=(
		nixpkgs#alejandra nixpkgs#bash nixpkgs#coreutils nixpkgs#curl
		nixpkgs#findutils nixpkgs#gawk nixpkgs#gnugrep nixpkgs#gnused
		nixpkgs#jq nixpkgs#nix
	)
	while [[ "$1" != -- ]]; do
		packages+=("nixpkgs#$1")
		shift
	done
	shift

	REPO_ROOT="$(cd "$root" && pwd -P)"
	UNIT_DIR="$(cd "$(dirname "$script")" && pwd -P)"
	[[ "${!guard:-0}" == 1 ]] && return 0
	command -v nix >/dev/null 2>&1 || die "Required command not found: nix"
	ref="$(update_checkout_ref "$REPO_ROOT")"
	exec nix --quiet --no-warn-dirty shell --no-write-lock-file --inputs-from "$ref" "${packages[@]}" \
		-c env "$guard=1" bash "$UNIT_DIR/$(basename "$script")" "$@"
}

# Policy paths are checkout-relative, without symlink or parent traversal.
resolve_repo_path() {
	local relative="$1" resolved
	case "/$relative/" in
	// | //* | */../* | */./*) die "Expected a repository-relative path: $relative" ;;
	esac
	resolved="$(realpath -m -- "$REPO_ROOT/$relative")"
	[[ "$resolved" == "$REPO_ROOT/$relative" ]] || die "Unsafe repository path: $relative"
	printf '%s\n' "$resolved"
}

init_update_options() {
	REQUESTED_VERSION=""
	FORCE=0
	REPORT=0
	COLOR_MODE=auto
}

# Standard single-package options; specialized suites retain their own parsers.
parse_update_args() {
	while (($#)); do
		case "$1" in
		--version | -v)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REQUESTED_VERSION="$2"
			shift
			;;
		--file | -f)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			TARGET_FILE="$2"
			shift
			;;
		--force) FORCE=1 ;;
		--report) REPORT=1 ;;
		--ansi | --color) COLOR_MODE=always ;;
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
}

validate_color() {
	case "$COLOR_MODE" in
	auto | always | never) ;;
	*) die "--color must be one of: auto, always, never" ;;
	esac
}

use_color() {
	case "$COLOR_MODE" in
	always) return 0 ;;
	never) return 1 ;;
	auto) [[ -t 1 ]] ;;
	*) die "--color must be one of: auto, always, never" ;;
	esac
}

resolve_source_file() {
	case "$1" in
	/*) printf '%s\n' "$1" ;;
	*) printf '%s/%s\n' "$REPO_ROOT" "$1" ;;
	esac
}

read_source_version() {
	[[ -f "$1" ]] || die "Target file not found: $1"
	sed -nE '/^[[:space:]]*version = "([^"]+)";/ {s/^[[:space:]]*version = "([^"]+)";.*/\1/p;q;}' "$1"
}

# Distinguish semver prerelease series from date-like numeric release labels.
is_attention_update() {
	local current="$1" latest="$2" scheme="${3:-numeric}"
	local current_major current_minor latest_major latest_minor
	[[ "$current" =~ ^v?([0-9]+)([._-]([0-9]+))? ]] || return 1
	current_major="${BASH_REMATCH[1]}"
	current_minor="${BASH_REMATCH[3]:-0}"
	[[ "$latest" =~ ^v?([0-9]+)([._-]([0-9]+))? ]] || return 1
	latest_major="${BASH_REMATCH[1]}"
	latest_minor="${BASH_REMATCH[3]:-0}"

	((10#$latest_major > 10#$current_major)) && return 0
	((10#$current_major == 0 && 10#$latest_major == 0 && 10#$latest_minor > 10#$current_minor)) || return 1
	[[ "$scheme" == semver ]] || {
		[[ "$current" =~ ^v?[0-9]+([._-][0-9]+){2,}$ &&
			"$latest" =~ ^v?[0-9]+([._-][0-9]+){2,}$ ]]
	}
}

print_update_line() {
	local line="$1" color="1;38;2;232;170;117"
	if [[ $# -ge 3 ]] && is_attention_update "$2" "$3" "${4:-numeric}"; then
		color="1;38;2;255;150;150"
	fi
	if use_color; then
		printf -- '- \033[%sm%s\033[0m\n' "$color" "$line"
	else
		printf -- '- %s\n' "$line"
	fi
}

report_version() {
	local name="$1" current="$2" latest="$3" scheme="${4:-plain}" suffix="${5:-}"
	if [[ "$current" == "$latest" ]]; then
		printf -- '- %s: %s [latest]\n' "$name" "$current"
	elif [[ "$scheme" == plain ]]; then
		print_update_line "$name: $current -> $latest$suffix"
	else
		print_update_line "$name: $current -> $latest$suffix" "$current" "$latest" "$scheme"
	fi
}

# Stage beside the destination. Call normally under errexit, not as a condition.
write_source_file() (
	local target="$1" staged
	shift
	staged="$(mktemp --suffix=.nix "$(dirname "$target")/.sources.XXXXXX")"
	trap 'rm -f -- "$staged"' EXIT
	"$@" >"$staged"
	alejandra --quiet "$staged"
	chmod 0644 "$staged"
	mv -T -- "$staged" "$target"
)

prefetch_sha256() {
	local url="$1"
	shift
	nix store prefetch-file --json --hash-type sha256 "$@" "$url" | jq -er .hash
}

build_staged_package() {
	nix --no-warn-dirty build --impure --no-link \
		--file "$(update_support_dir)/staged-package.nix" \
		--argstr repoRoot "$REPO_ROOT" --argstr packagePath "$1"
}

fake_output_hash() {
	printf '%s\n' 'sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
}

# Accept only the single fixed-output mismatch from our placeholder probe.
fixed_output_hash() {
	local label="$1" output hash
	shift
	if output="$("$@" 2>&1)"; then
		die "Expected fake $label build to fail, but it succeeded"
	fi
	if ! hash="$(awk -v expected="$(fake_output_hash)" '
		/hash mismatch in fixed-output derivation / { count++; active = 1; matches = 0; next }
		active && $1 == "specified:" { matches = ($2 == expected); next }
		active && $1 == "got:" {
			if (matches && NF == 2) { print $2; found++ }
			active = 0
		}
		END { if (count != 1 || found != 1) exit 1 }
	' <<<"$output")" || [[ ! "$hash" =~ ^sha256-[A-Za-z0-9+/]{43}=$ ]]; then
		printf '%s\n' "$output" >&2
		die "Could not determine $label from the placeholder hash mismatch"
	fi
	printf '%s\n' "$hash"
}
