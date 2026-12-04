# Z-Push calendar regression checks

Run against the packaged sources, with PHP `curl`, `mbstring`, `SimpleXML`,
`xml`, and AWL. From the worktree root:

```sh
pkg=$(nix build --offline --no-link --print-out-paths .#z-push)
awl=$(nix build --offline --no-link --print-out-paths .#z-push.passthru.awl)
php=$(nix build --offline --inputs-from . --no-link --print-out-paths nixpkgs#php)
for test in pkgs/ext/z-push/tests/test-{dav,timezones}.php; do
  "$php/bin/php" "$test" "$pkg/share/z-push" "$awl/share/awl/inc"
done
```

The tests exercise the packaged CalDAV parser, change sink and calendar
serializer without a network connection or device. The DAV fixture checks object
rows, deletion notifications, expired-token recovery (including empty folders),
and transient errors. The timezone fixture checks conflicting names, fixed
offsets, both hemispheres' DST rules, recurrence safety, and calendar round
trips.
