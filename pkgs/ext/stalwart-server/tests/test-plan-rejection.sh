#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
set -Eeuo pipefail

main() (
	local tests plan mode status output query_status
	tests="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
	# shellcheck source=cli-compatibility.sh
	source "$tests/cli-compatibility.sh"
	mkdir -p "$tests/../../../../tmp"
	cd "$tests/../../../../tmp"
	plan="$(mktemp plan-rejection.XXXXXX)"
	trap '[[ "$plan" =~ ^plan-rejection\.[[:alnum:]]{6}$ ]] && rm -f -- "$plan"' EXIT
	STALWART_PLAN_HOST_PATH="$PWD/$plan"

	# Observed with CLI 2.0.1 and synthetic schema/session responses.
	# shellcheck disable=SC2016 # Backticks are literal CLI output.
	local diagnostic='error: invalid plan NDJSON on line 1: unknown variant `invalid-operation`, expected one of `update`, `destroy`, `create`, `upsert`, `reconcile` at line 1 column 28'
	helper() {
		if [[ $1 == recovery-cli && $2 == query && $3 == Account ]]; then
			printf '%s\n' '{"id":"fixture-user"}'
			return "$query_status"
		fi
		[[ $# == 1 && $1 == apply ]] || return 99
		[[ $(<"$STALWART_PLAN_HOST_PATH") == '{"@type":"invalid-operation","object":"Domain"}' ]] || return 99
		printf 'mock-credential\n' >&2
		case "$mode" in
		rejected | timeout | success) printf '%s\n' "$diagnostic" >&2 ;;
		readiness) printf 'Stalwart recovery container exited before its API became ready\n' >&2 ;;
		transport) printf 'error: error sending request for url (fixture/jmap/session)\n' >&2 ;;
		other-plan) printf '%s\n' "${diagnostic/invalid-operation/other-operation}" >&2 ;;
		stdout) printf '%s\n' "$diagnostic" ;;
		esac
		case "$mode" in
		success) return 0 ;;
		timeout) return 124 ;;
		*) return 1 ;;
		esac
	}

	for mode in rejected readiness transport other-plan stdout timeout success; do
		status=0
		output="$(expect_plan_rejection 2>&1)" || status=$?
		[[ "$output" != *mock-credential* ]]
		if [[ "$mode" == rejected ]]; then
			test "$status" = 0
		else
			test "$status" = 1
		fi
	done
	# Even matching JSON from jq must not mask a failed helper query.
	for query_status in 0 23; do
		status=0
		expect_snapshot account_snapshot '[{"id":"fixture-user"}]' || status=$?
		test "$status" = "$query_status"
	done
	printf 'Plan rejection and snapshot checks passed\n'
)

main "$@"
