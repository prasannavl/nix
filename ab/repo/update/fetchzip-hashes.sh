#!/usr/bin/env bash
set -Eeuo pipefail

main() {
	local file
	local url
	local hash
	local eval_result
	local -a target_files=()

	# shellcheck source-path=SCRIPTDIR
	# shellcheck source=lib.sh
	source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
	[[ $# == 2 ]] || die "Usage: fetchzip-hashes.sh REPO_ROOT SOURCE_DIR"
	update_runtime_shell "$1" "${BASH_SOURCE[0]}" UPDATE_FETCHZIP_HASHES_IN_NIX_SHELL -- "$@"
	TARGET_DIR="$(resolve_repo_path "$2")"

	if [[ -d "$TARGET_DIR" ]]; then
		while IFS= read -r -d '' file; do
			target_files+=("$file")
		done < <(find "$TARGET_DIR" -type f -name '*.nix' -print0)
	fi

	if [[ "${#target_files[@]}" -eq 0 ]]; then
		echo "No fetchzip package files found under ${TARGET_DIR#"$REPO_ROOT"/}"
		return
	fi

	for file in "${target_files[@]}"; do
		eval_result="$(FILE_PATH="$file" nix eval --raw --impure --expr '
      let
        f = import (builtins.toPath (builtins.getEnv "FILE_PATH"));
        functionArgs = builtins.functionArgs f;
      in
        if !(builtins.hasAttr "fetchzip" functionArgs) then
          "__SKIP__"
        else
          let
            args = builtins.mapAttrs (name: _:
              if name == "stdenv" then { mkDerivation = x: x; }
              else if name == "fetchzip" then (x: x)
              else {}
            ) functionArgs;
            pkg = f args;
          in
            if pkg ? src && pkg.src ? url then pkg.src.url else "__SKIP__"
    ')"
		if [ "$eval_result" = "__SKIP__" ]; then
			continue
		fi
		url="$eval_result"
		hash="$(prefetch_sha256 "$url" --unpack)"
		sed -E -i "s#(sha256 = \").*(\";)#\1$hash\2#" "$file"
		echo "$(basename "$file"): $hash"
	done
}

main "$@"
