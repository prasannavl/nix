#!/usr/bin/env bash
set -Eeuo pipefail

main() {
	local root ref
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
	# shellcheck source=scripts/checkout.sh
	source "$root/scripts/checkout.sh"
	ref="$(checkout_ref "$root")"
	exec nix run --no-write-lock-file "$ref#update" -- --repo "$root" "$@"
}

main "$@"
