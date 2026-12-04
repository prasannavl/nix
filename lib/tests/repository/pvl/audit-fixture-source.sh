#!/usr/bin/env bash
set -euo pipefail

if rg -n -- "$1" "$2"; then
	echo "unexpected external fixture reference in $2" >&2
	exit 1
else
	# Only 'no matches' passes, not an unreadable or missing input.
	[[ $? == 1 ]]
fi
