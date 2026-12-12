#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
	cat <<EOF
Usage: update [options]

Runs all repo maintenance update scripts:
  flake lock updates
  external sources in the configured source roots
  Podman Compose image pins from evaluated deployments and shared defaults

GitHub auth: GITHUB_TOKEN, GH_TOKEN, then a gh login for github.com; otherwise public.

Options:
  --repo PATH           Target Git checkout (default: current checkout).
  --skip-flake          Do not update flake locks.
  --only-flake          Only update flake locks.
  --skip-ext            Do not process external source units.
  --only-ext            Only process external source units.
  --skip-ext-NAME       Skip external source unit NAME. May be repeated.
  --only-ext-NAME       Only process external source unit NAME. May be repeated.
  --skip-pkgs-ext       Do not process package-owned external source units.
  --only-pkgs-ext       Only process package-owned external source units.
  --skip-images         Do not process Podman Compose image pins.
  --only-images         Only process Podman Compose image pins.
  --dry-run             With --only-images, validate proposed edits without writing.
  --jobs N              Parallel lookup jobs. Default: 16.
  --ansi                Always use ANSI styling for report updates.
  --color[=WHEN]        Status styling: auto, always, never. Default: auto.
  --report              Print version status without updating.
EOF
}

configure_github_nix_access_token() {
	# Keep credentials out of xtrace; restore options on return.
	local -
	set +x
	local github_token="${GITHUB_TOKEN:-${GH_TOKEN:-}}" token_setting="" token_source="environment"

	if [[ -z "$github_token" ]] && command -v gh >/dev/null 2>&1; then
		github_token="$(GH_PROMPT_DISABLED=1 gh auth token --hostname github.com </dev/null 2>/dev/null)" ||
			github_token=""
		token_source="gh"
	fi
	if [[ -z "$github_token" ]]; then
		printf 'GitHub auth: public\n' >&2
		return 0
	fi
	if [[ "$github_token" == *[$' \t\r\n']* ]]; then
		die "GitHub token must not contain whitespace"
	fi

	# Share the token with source reporters and native Nix.
	export GITHUB_TOKEN="$github_token"
	token_setting="extra-access-tokens = github.com=${github_token}"
	case $'\n'"${NIX_CONFIG:-}"$'\n' in
	*$'\n'"${token_setting}"$'\n'*) ;;
	*)
		if [[ -n "${NIX_CONFIG:-}" ]]; then
			export NIX_CONFIG="${NIX_CONFIG}"$'\n'"${token_setting}"
		else
			export NIX_CONFIG="$token_setting"
		fi
		;;
	esac
	printf 'GitHub auth: using token from %s\n' "$token_source" >&2
}

init_vars() {
	REPO_ROOT=""
	DRY_RUN=0
	UPDATE_HELPER="$SUPPORT_DIR/helper.py"
	SKIP_FLAKE=0
	ONLY_FLAKE=0
	SKIP_EXT=0
	ONLY_EXT=0
	SKIP_PKGS_EXT=0
	ONLY_PKGS_EXT=0
	SKIP_IMAGES=0
	ONLY_IMAGES=0
	RUN_FLAKES=1
	RUN_EXT=1
	RUN_PKGS_EXT=1
	RUN_IMAGES=1
	REPORT=0
	REPORT_JOBS=16
	COLOR_MODE="auto"
	ONLY_EXT_NAMES=()
	SKIP_EXT_NAMES=()
	REPORT_FAILURES=()
	EXT_SOURCES=()
	PACKAGE_SOURCES=()
}

parse_args() {
	while [[ $# -gt 0 ]]; do
		case "$1" in
		--help | -h)
			usage
			exit 0
			;;
		--dry-run) DRY_RUN=1 ;;
		--repo)
			[[ $# -ge 2 && -n "$2" ]] || die "Missing value for $1"
			REPO_ROOT="$2"
			shift 2
			continue
			;;
		--skip-flake)
			SKIP_FLAKE=1
			;;
		--only-flake)
			ONLY_FLAKE=1
			;;
		--skip-ext)
			SKIP_EXT=1
			;;
		--only-ext)
			ONLY_EXT=1
			;;
		--skip-pkgs-ext)
			SKIP_PKGS_EXT=1
			;;
		--only-pkgs-ext)
			ONLY_PKGS_EXT=1
			;;
		--skip-images)
			SKIP_IMAGES=1
			;;
		--only-images)
			ONLY_IMAGES=1
			;;
		--jobs | -j)
			[[ $# -ge 2 ]] || die "Missing value for $1"
			REPORT_JOBS="$2"
			shift 2
			continue
			;;
		--ansi)
			COLOR_MODE="always"
			;;
		--color)
			COLOR_MODE="always"
			;;
		--color=*)
			COLOR_MODE="${1#--color=}"
			;;
		--skip-ext-*)
			SKIP_EXT_NAMES+=("${1#--skip-ext-}")
			;;
		--only-ext-*)
			ONLY_EXT_NAMES+=("${1#--only-ext-}")
			;;
		--report)
			REPORT=1
			;;
		*)
			die "Unknown argument: $1"
			;;
		esac
		shift
	done
}

resolve_repo() {
	if [[ -z "$REPO_ROOT" ]]; then
		REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" ||
			die "Expected a Git checkout; specify --repo PATH"
	fi
	REPO_ROOT="$(cd "$REPO_ROOT" && pwd -P)" || die "Cannot open target checkout"
	local git_root
	git_root="$(git -C "$REPO_ROOT" rev-parse --show-toplevel 2>/dev/null)" ||
		die "Expected a Git checkout containing flake.nix: $REPO_ROOT"
	[[ "$(realpath -- "$git_root")" == "$REPO_ROOT" && -f "$REPO_ROOT/flake.nix" && ! -L "$REPO_ROOT/flake.nix" ]] ||
		die "Expected a Git checkout root containing flake.nix: $REPO_ROOT"
	[[ -f "$POLICY_FILE" ]] || die "Missing bound update policy: $POLICY_FILE"
	POLICY_FILE="$(realpath -- "$POLICY_FILE")"
	python3 "$UPDATE_HELPER" validate-policy --root "$REPO_ROOT" --policy "$POLICY_FILE"
	EXT_DIR="$REPO_ROOT/$(jq -er '.sourceRoots.external' "$POLICY_FILE")"
	PKGS_EXT_DIR="$REPO_ROOT/$(jq -er '.sourceRoots.packages' "$POLICY_FILE")"
	if ((RUN_EXT)); then
		[[ -d "$EXT_DIR" ]] || die "Missing external source root: $EXT_DIR"
	fi
	if ((RUN_PKGS_EXT)); then
		[[ -d "$PKGS_EXT_DIR" ]] || die "Missing package source root: $PKGS_EXT_DIR"
	fi
	if ((RUN_IMAGES)); then
		[[ -f "$IMAGE_QUERY" ]] || die "Missing bound image query: $IMAGE_QUERY"
		IMAGE_QUERY="$(realpath -- "$IMAGE_QUERY")"
	fi
	cd "$REPO_ROOT"
}

contains_name() {
	local needle="$1"
	shift

	local name
	for name in "$@"; do
		[[ "$name" == "$needle" ]] && return 0
	done
	return 1
}

normalize_options() {
	local select_ext=0 name
	((ONLY_EXT || ${#ONLY_EXT_NAMES[@]} > 0)) && select_ext=1

	((!DRY_RUN || (ONLY_IMAGES && !REPORT))) || die "--dry-run requires --only-images without --report"
	((ONLY_FLAKE + select_ext + ONLY_PKGS_EXT + ONLY_IMAGES <= 1)) ||
		die "Select at most one --only-* update group"
	((!(SKIP_FLAKE && ONLY_FLAKE))) || die "--skip-flake cannot be combined with --only-flake"
	((!(SKIP_EXT && select_ext))) || die "--skip-ext cannot be combined with --only-ext or --only-ext-NAME"
	((!(SKIP_IMAGES && ONLY_IMAGES))) || die "--skip-images cannot be combined with --only-images"
	((!(SKIP_PKGS_EXT && ONLY_PKGS_EXT))) || die "--skip-pkgs-ext cannot be combined with --only-pkgs-ext"
	[[ "$REPORT_JOBS" =~ ^[1-9][0-9]*$ ]] || die "--jobs must be a positive integer"
	validate_color

	for name in "${ONLY_EXT_NAMES[@]}"; do
		contains_name "$name" "${SKIP_EXT_NAMES[@]}" &&
			die "--only-ext-${name} cannot be combined with --skip-ext-${name}"
	done

	RUN_FLAKES=$((!SKIP_FLAKE))
	RUN_EXT=$((!SKIP_EXT))
	RUN_PKGS_EXT=$((!SKIP_PKGS_EXT))
	RUN_IMAGES=$((!SKIP_IMAGES))
	if ((ONLY_FLAKE || select_ext || ONLY_PKGS_EXT || ONLY_IMAGES)); then
		RUN_FLAKES=$ONLY_FLAKE
		RUN_EXT=$select_ext
		RUN_PKGS_EXT=$ONLY_PKGS_EXT
		RUN_IMAGES=$ONLY_IMAGES
	fi
	((RUN_FLAKES || RUN_EXT || RUN_PKGS_EXT || RUN_IMAGES)) || die "No update groups selected"
}

find_flake_dirs() {
	# update-helper owns discovery so Git-ignored scratch trees (tmp/, worktrees/)
	# never reach `nix flake update`. NUL separation keeps repository paths safe.
	python3 "$UPDATE_HELPER" flake-dirs --null --root "$REPO_ROOT" --policy "$POLICY_FILE"
}

update_flakes() {
	local dir
	local -a flake_dirs=()

	# Fail before any lock changes on an invalid wrapper or incomplete discovery.
	python3 "$UPDATE_HELPER" child-refs --root "$REPO_ROOT" --policy "$POLICY_FILE" --validate
	mapfile -t -d '' flake_dirs < <(find_flake_dirs)
	wait "$!" || die "Could not discover repository flake directories"
	(("${#flake_dirs[@]}" > 0)) && [[ "${flake_dirs[0]}" == "$REPO_ROOT" ]] ||
		die "Root flake.lock not discovered under $REPO_ROOT"

	echo "==> Updating root flake: $REPO_ROOT"
	nix flake update --flake .

	echo "==> Synchronizing retained child input refs"
	python3 "$UPDATE_HELPER" child-refs --root "$REPO_ROOT" --policy "$POLICY_FILE" --write

	for dir in "${flake_dirs[@]}"; do
		[[ "$dir" == "$REPO_ROOT" ]] && continue
		echo "==> Updating child flake: ${dir#"$REPO_ROOT"/}"
		(cd "$dir" && nix flake update --flake .)
	done
}

report_flakes() {
	(cd "$REPO_ROOT" && nix --no-warn-dirty flake metadata --no-write-lock-file --json .) |
		python3 -c '
import json
import sys

metadata = json.load(sys.stdin)
nodes = metadata.get("locks", {}).get("nodes", {})
for name in sorted(k for k in nodes if k != "root"):
    locked = nodes[name].get("locked", {})
    if "rev" in locked:
        version = locked["rev"][:12]
    elif "ref" in locked:
        version = locked["ref"]
    elif "narHash" in locked:
        version = locked["narHash"]
    else:
        version = locked.get("type", "unknown")
    print(f"- {name}: {version}")
'
}

print_section_title() {
	local title="$1"
	if use_color; then
		printf '\033[1;38;2;255;255;255m%s\033[0m\n' "$title"
	else
		printf '%s\n' "$title"
	fi
}

# Source units are exactly one directory below their configured roots.
# Discover and validate once, before any selected phase can write.
discover_source_units() {
	local root="$1" unit source updater
	local -n result="$2"
	[[ -d "$root" && -r "$root" && -x "$root" ]] || die "Cannot inspect source root: $root"
	for unit in "$root"/*; do
		[[ ! -L "$unit" ]] || die "Unsafe source unit alias: $unit"
		[[ -d "$unit" ]] || continue
		[[ -r "$unit" && -x "$unit" ]] || die "Cannot inspect source unit: $unit"
		source="$unit/sources.nix"
		updater="$unit/update.sh"
		[[ ! -L "$source" && ! -L "$updater" ]] || die "Unsafe source unit files: $unit"
		if [[ -e "$updater" ]]; then
			[[ -f "$updater" && -x "$updater" ]] || die "External updater is not executable: ${updater#"$REPO_ROOT"/}"
			[[ -f "$source" ]] || die "External updater has no sibling sources.nix: ${updater#"$REPO_ROOT"/}"
		fi
		if [[ -e "$source" ]]; then
			[[ -f "$source" && -r "$source" ]] || die "Invalid source file: $source"
			result+=("$source")
		fi
	done
}

prepare_sources() {
	local source name requested
	local -a ext_names=() selected=()

	shopt -s nullglob dotglob
	if ((RUN_EXT || ${#ONLY_EXT_NAMES[@]} || ${#SKIP_EXT_NAMES[@]})); then
		discover_source_units "$EXT_DIR" EXT_SOURCES
		for source in "${EXT_SOURCES[@]}"; do
			name="${source%/*}"
			ext_names+=("${name##*/}")
		done
		for requested in "${ONLY_EXT_NAMES[@]}" "${SKIP_EXT_NAMES[@]}"; do
			contains_name "$requested" "${ext_names[@]}" || die "No external source unit found for: ${requested}"
		done
		if ((RUN_EXT)); then
			for source in "${EXT_SOURCES[@]}"; do
				name="${source%/*}"
				name="${name##*/}"
				if (("${#ONLY_EXT_NAMES[@]}" > 0)) && ! contains_name "$name" "${ONLY_EXT_NAMES[@]}"; then
					continue
				fi
				contains_name "$name" "${SKIP_EXT_NAMES[@]}" || selected+=("$source")
			done
		fi
		EXT_SOURCES=("${selected[@]}")
	fi
	if ((RUN_PKGS_EXT)); then
		discover_source_units "$PKGS_EXT_DIR" PACKAGE_SOURCES
	fi
}

run_external_updates() {
	local source updater
	local -a update_scripts=()

	for source in "${EXT_SOURCES[@]}" "${PACKAGE_SOURCES[@]}"; do
		updater="${source%/*}/update.sh"
		[[ -x "$updater" ]] && update_scripts+=("$updater")
	done
	if (("${#update_scripts[@]}" == 0)); then
		echo "No external update scripts selected."
		return
	fi
	for updater in "${update_scripts[@]}"; do
		echo "Running ${updater#"$REPO_ROOT"/}"
		"$updater"
	done
}

wait_report_job() {
	local pid="$1" label="$2" status
	if wait "$pid"; then
		return 0
	else
		status=$?
		REPORT_FAILURES+=("$label (exit $status)")
		return "$status"
	fi
}

run_source_report() {
	local max_jobs="$1"
	local root="$2"
	shift 2
	local sources_file update_script index
	local -a report_sources=()
	local -a report_commands=()
	local -a pids=()
	local -a labels=()
	local -a report_args=(--report "--color=${COLOR_MODE}")
	local status=0

	for sources_file in "$@"; do
		update_script="${sources_file%/*}/update.sh"
		if [[ -x "$update_script" ]]; then
			report_commands+=("$update_script")
		else
			report_sources+=("$sources_file")
		fi
	done

	if ((${#report_commands[@]} == 0 && ${#report_sources[@]} == 0)); then
		echo "No external source units selected."
		return
	fi

	for update_script in "${report_commands[@]}"; do
		"$update_script" "${report_args[@]}" &
		pids+=("$!")
		labels+=("${update_script#"$REPO_ROOT"/}")
		while ((${#pids[@]} >= max_jobs)); do
			wait_report_job "${pids[0]}" "${labels[0]}" || status=$?
			pids=("${pids[@]:1}")
			labels=("${labels[@]:1}")
		done
	done
	for index in "${!pids[@]}"; do
		wait_report_job "${pids[index]}" "${labels[index]}" || status=$?
	done
	if (("${#report_sources[@]}" > 0)); then
		python3 "$UPDATE_HELPER" report-sources \
			--jobs "$max_jobs" "--color=${COLOR_MODE}" "${report_sources[@]}" || {
			status=$?
			REPORT_FAILURES+=("${root#"$REPO_ROOT"/} source report (update/helper.py report-sources) (exit $status)")
		}
	fi
	((status == 0)) || return "$status"
}

run_podman_images() (
	cd "$REPO_ROOT"
	python3 "$SUPPORT_DIR/images.py" --policy "$POLICY_FILE" --query "$IMAGE_QUERY" "$@"
)

run_report() {
	local status=0
	local printed_section=0

	if ((RUN_FLAKES)); then
		print_section_title "flake:"
		report_flakes || {
			status=$?
			REPORT_FAILURES+=("flake metadata (exit $status)")
		}
		printed_section=1
	fi

	if ((RUN_EXT)); then
		((printed_section)) && echo
		print_section_title "${EXT_DIR#"$REPO_ROOT"/}:"
		run_source_report "$REPORT_JOBS" "$EXT_DIR" "${EXT_SOURCES[@]}" || status=$?
		printed_section=1
	fi

	if ((RUN_PKGS_EXT)); then
		((printed_section)) && echo
		print_section_title "${PKGS_EXT_DIR#"$REPO_ROOT"/}:"
		run_source_report "$REPORT_JOBS" "$PKGS_EXT_DIR" "${PACKAGE_SOURCES[@]}" || status=$?
		printed_section=1
	fi

	if ((RUN_IMAGES)); then
		((printed_section)) && echo
		print_section_title "podman-compose images:"
		run_podman_images \
			--report --jobs "$REPORT_JOBS" "--color=${COLOR_MODE}" || {
			status=$?
			REPORT_FAILURES+=("update/images.py (exit $status)")
		}
	fi

	if ((status != 0)); then
		printf '\nReport failures:\n' >&2
		printf -- '- %s\n' "${REPORT_FAILURES[@]}" >&2
		return "$status"
	fi
}

run_updates() {
	if ((REPORT)); then
		run_report
		return
	fi

	if ((RUN_FLAKES)); then
		update_flakes
	fi
	if ((RUN_EXT || RUN_PKGS_EXT)); then
		run_external_updates
	fi
	if ((RUN_IMAGES)); then
		local -a args=(--jobs "$REPORT_JOBS" "--color=${COLOR_MODE}")
		if ((DRY_RUN)); then
			args+=(--dry-run)
			echo "Previewing podman-compose image edits:"
		else
			echo "Updating podman-compose images:"
		fi
		run_podman_images "${args[@]}"
	fi
}

main() {
	SUPPORT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
	# shellcheck source-path=SCRIPTDIR
	# shellcheck source=lib.sh
	source "$SUPPORT_DIR/lib.sh"
	# Private constructor arguments; only the remaining options belong to the CLI.
	local POLICY_FILE="${1:?missing bound policy}" IMAGE_QUERY="${2:?missing bound image query}"
	shift 2
	init_vars
	parse_args "$@"
	normalize_options
	resolve_repo
	prepare_sources
	configure_github_nix_access_token
	run_updates
}

main "$@"
