#!/usr/bin/env bash
# Exercise mode selection with the real metadata evaluator, never an image or flake.
set -Eeuo pipefail

tests="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
tmp="$(cd "${TMPDIR:-/tmp}" && pwd -P)"
repo="$(mktemp -d "$tmp/stalwart-test.XXXXXX")"
trap '[[ ${repo%/*} == "$tmp" && ${repo##*/} =~ ^stalwart-test\.[[:alnum:]]{6}$ && -d $repo && ! -L $repo ]] && rm -rf -- "$repo"' EXIT
pkg="$repo/pkgs/ext/stalwart-server"
mkdir -p "$pkg/tests" "$repo/bin" "$repo/cli/bin"
cp "$tests/cli-compatibility.sh" "$pkg/tests/"
release=stalwart-upstream-9_1_2
printf -v digest 'sha256:%064x' 42
ref="docker.io/fixture/stalwart:v9.1.2@$digest"
cat >"$pkg/sources.nix" <<EOF
{
  $release = {
    kind = "registry-tags";
    registry = "registry-1.docker.io";
    repository = "fixture/stalwart";
    tagPrefix = "v";
    version = "9.1.2";
    imageDigest = "$digest";
  } // builtins.fromJSON (builtins.readFile ./override.json);
}
EOF
printf '{}\n' >"$pkg/override.json"

real_nix="$(type -P nix)"
export real_nix repo PATH="$repo/bin:$PATH"
printf '#!/bin/sh\necho 1000\n' >"$repo/bin/id"
cat >"$repo/bin/git" <<'SH'
#!/usr/bin/env bash
[[ $* == 'rev-parse --path-format=absolute --git-common-dir' ]] || exit 99
printf '%s/.git\n' "$repo"
SH
cat >"$repo/bin/nix" <<'SH'
#!/usr/bin/env bash
set -eu
case "$1 $2 $3" in
'--offline eval --json')
	[[ $# == 6 && $4 == --file && $5 == "$repo/pkgs/ext/stalwart-server/sources.nix" ]] || exit 99
	exec "$real_nix" "$@" ;;
'--offline eval --raw') echo cached-cli >>"$repo/events"; echo "$repo/cli" ;;
'build --impure --out-link') echo build-cli >>"$repo/events" ;;
'build --out-link '*) echo build-patched >>"$repo/events" ;;
'eval --raw .#stalwart-server') echo 'localhost/fixture:patched' ;;
*) echo "Unexpected nix: $*" >&2; exit 99 ;;
esac
SH
cat >"$repo/bin/podman" <<'SH'
#!/usr/bin/env bash
set -eu
# Use the actual isolation wrapper. Its clean environment has no fixture vars.
repo="${0%/bin/podman}"
[[ $1 == --remote=false && $2 == --root && $3 == "$repo/tmp"/sc.??????/store && $8 == --storage-driver=vfs ]] || exit 99
store="$3"
shift 8
case "$1 $2" in
'images --all')
	if [[ -f "$store/loaded" ]]; then
		cat "$repo/visible-ids" "$repo/hidden-ids"
	else
		echo empty-store >>"$repo/events"
	fi ;;
'images --no-trunc') cat "$repo/visible-ids" ;;
'load --input')
	mkdir -p "$store"
	touch "$store/loaded"
	echo "load ${3##*/}" >>"$repo/events" ;;
'image exists') echo "exists $3" >>"$repo/events" ;;
'pull '* | 'run --pull=never') echo "$*" >>"$repo/events" ;;
'unshare rm') : ;; # Let outer cleanup remove the fixture.
*) echo "Unexpected podman: $*" >&2; exit 99 ;;
esac
SH
chmod +x "$repo/bin/"*

run() {
	# shellcheck disable=SC2016
	bash -c 'source "$1"; shift; test_image() { echo "test $1" >>"$repo/events"; podman run "$2"; }; main "$@"' \
		bash "$pkg/tests/cli-compatibility.sh" "$@"
}
reject() {
	if run "$@" >"$repo/output" 2>&1; then
		printf 'Unexpected success: %q ' "$@" >&2
		exit 1
	fi
}
: >"$repo/events"
reject
reject --upstream-release
reject --upstream-release stalwart-server
reject --upstream-release "$release.foo"
reject --upstream-release stalwart-upstream-9_9_9
reject "$repo/nonexistent" "${digest#*:}"
reject "$pkg/sources.nix" "$digest"
[[ ! -e $repo/tmp && ! -s $repo/events ]]

# Override one field in the fixture only. In particular a valid digest followed
# by a newline must not become valid via shell command substitution or a $ anchor.
for override in '{"kind":"github-tags"}' '{"version":"9.1.3"}' '{"imageDigest":null}' '{"imageDigest":""}' \
	'{"imageDigest":"sha256:abc"}' "{\"imageDigest\":\"${digest}0\"}" "{\"imageDigest\":\"$digest\\n\"}"; do
	printf '%s\n' "$override" >"$pkg/override.json"
	reject --upstream-release "$release"
	grep -Fq 'invalid Stalwart upstream release metadata' "$repo/output"
	[[ ! -e $repo/tmp && ! -s $repo/events ]]
done
printf '{}\n' >"$pkg/override.json"
run --upstream-release "$release"
diff -u "$repo/events" - <<EOF
build-cli
empty-store
build-patched
load server
exists localhost/fixture:patched
test patched
run --pull=never localhost/fixture:patched
pull $ref
test $release
run --pull=never $ref
EOF

: >"$repo/events"
printf 'fixture archive\n' >"$repo/archive"
sha="$(sha256sum <"$repo/archive")"
sha="${sha%% *}"
reject "$repo/archive" "${digest#*:}"
grep -Fq 'independently qualified SHA-256' "$repo/output"
[[ ! -s $repo/events ]]
reject "$repo/archive" "$sha"
grep -Fq 'CLI not available locally' "$repo/output"
diff -u "$repo/events" - <<<'cached-cli'
: >"$repo/events"
touch "$repo/cli/bin/stalwart-cli"
chmod +x "$repo/cli/bin/stalwart-cli"
printf -v image_id 'sha256:%064x' 17
reject_multiple_ids() {
	: >"$repo/events"
	reject "$repo/archive" "$sha"
	grep -Fq 'Expected exactly one loaded image ID' "$repo/output"
	diff -u "$repo/events" - <<EOF
cached-cli
empty-store
load server.tar
EOF
}
printf '%s\n' "$image_id" "$digest" >"$repo/visible-ids"
: >"$repo/hidden-ids"
reject_multiple_ids
# The default listing omits the second (intermediate) image ID.
printf '%s\n' "$image_id" >"$repo/visible-ids"
printf '%s\n' "$digest" >"$repo/hidden-ids"
reject_multiple_ids
# Two tags for one ID still qualify as a single image.
: >"$repo/events"
printf '%s\n' "$image_id" "$image_id" >"$repo/visible-ids"
: >"$repo/hidden-ids"
run "$repo/archive" "$sha"
diff -u "$repo/events" - <<EOF
cached-cli
empty-store
load server.tar
test qualified
run --pull=never $image_id
EOF
[[ -z $(find "$repo/tmp" -mindepth 1 -print -quit) ]]
printf 'Release and archive selection checks passed\n'
