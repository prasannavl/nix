#!/usr/bin/env bash
set -Eeuo pipefail

checkout_ref() {
	local root="$1"
	if [[ ! -e "$root/.git" || ! -f "$root/flake.nix" ]]; then
		printf 'Not a Pvl checkout: %s\n' "$root" >&2
		return 1
	fi
	PVL_CHECKOUT="$root" nix eval --raw --impure --expr '
	  builtins.flakeRefToString { type = "git"; url = builtins.getEnv "PVL_CHECKOUT"; }'
}
