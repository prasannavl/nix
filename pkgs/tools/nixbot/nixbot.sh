#!/usr/bin/env bash
set -Eeuo pipefail

# Older controllers re-exec this file in the selected Pvl worktree.
main() {
	local root ref
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
	# shellcheck source=scripts/checkout.sh
	source "$root/scripts/checkout.sh"
	ref="$(checkout_ref "$root")"
	exec nix run --no-write-lock-file --max-jobs 0 --builders '' "$ref#nixbot" -- "$@"
}

main "$@"
