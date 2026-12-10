# Stalwart CLI qualification boundary

- PVL exposes `pkgs/ext/stalwart-server` as a package; no PVL host selects a
  Stalwart service. Keep
  `localhost/abird/stalwart:0.16.11-bind-template-c226abf1bb65`, its build
  features, base image, patch stack and existing passthru unchanged.
- `lib/overlays/default.nix` selects the CLI from `lib/ext/stalwart-cli`. Its
  `2.0.1` pin, four release hashes and updater already match `6b590ebed`; do not
  replay the intermediate `2.0.0` bump (`f3978ff0e`).
- The server's `pkgOps` registration selects `lib-stalwart-cli` and
  `lib-stalwart-helper` for changes under the server package, the CLI source
  unit or `ab/services/stalwart/helper.sh`. The former exercises the pinned
  parser for query, DNS read, dry-run and account commands; the latter runs
  helper regressions with fake clients and runtimes. Neither requires an
  archive, contacts a server or qualifies a server image.

## Why the image gate is manual

The patched server recipe builds `--locked -p stalwart` without an explicit
non-enterprise feature policy. Its local executable overlays a
`stalwartlabs/stalwart` base. An offline inspection of a cached archive with the
selected tag found `/usr/local/bin/stalwart` in two lower layers and
`crates/common/src/enterprise/license.rs` in the top executable. Neither the
`AGPL-3.0-only` Nix metadata nor running without a license key proves the
resulting artifact is OSS-only.

`dce9ea6d4` pins an OCI index (`v0.16.27`,
`sha256:c429b311c93db5606598abc1c68225a85a6953183848ae01bee9c6a98885836c`); it
does not attest the edition or specify an archive hash. Both repositories
catalog those exact bytes as `stalwart-upstream-0_16_27`. The source reporter
can check for newer tags, but cannot rewrite the pin. PVL does not select or
pull it in its default gate. An explicit `--upstream-release` run compares the
patched image with the specified upstream pin; that is a compatibility check,
not the OSS-only qualification below. Root stable Nixpkgs
(`.nodes[.nodes.root.inputs.nixpkgs]`, `02c2b5b`) packages `0.15.5`, not a
matching `stalwart_0_16` fixture.

## Running the isolated check

Supply an **independently qualified** single-image archive of the patched
release or a target proposed for OSS migration, plus its qualified archive
SHA-256. Evidence must tie those bytes to an AGPL-only Stalwart artifact or an
explicit local non-enterprise build, including effective features and base
layers. No artifact has cleared that gate here. Do not substitute a tag, index
digest or self-reported version.

```sh
bash pkgs/ext/stalwart-server/tests/cli-compatibility.sh "$qualified_archive" "$qualified_archive_sha256"
```

The manual check (`d691351c3`, `ceb9dc700`) needs Linux, rootless Podman, the
realized repository-pinned CLI and local flake inputs. It verifies a private
copy of the archive, loads it in an empty private store and runs by image ID
with pulls disabled. Disposable RocksDB state covers query/DNS JSON, dry-run,
user create/update/delete, repeat convergence and recovery cleanup after a
rejected plan. It uses the helper's normal readiness budget. A failed query is
not an empty result; rejecting the plan requires exit 1 and the pinned CLI's
line-1 diagnostic naming `invalid-operation`. A readiness or transport failure
does not count. The live scenario is not a default lint/flake check.

Run the shared assertion regression without a server or archive:

```sh
bash pkgs/ext/stalwart-server/tests/test-plan-rejection.sh
bash pkgs/ext/stalwart-server/tests/test-compatibility-selection.sh
```

Pre-cache the pinned CLI and flake inputs for the archive run. `nix --offline`
is not a network sandbox; the no-pull guarantee applies to the Podman image.

A pass applies only to CLI behavior on the supplied bytes. Before any production
change, independently establish parity for LDAP bind-DN, DMARC/SPF, IMAP
STARTTLS/IDLE/STORE/quota and calendar/iMIP interoperability and policy. Keep
the OpenTelemetry source repair until vendoring and the build succeed without
it. Neither this scenario nor the other host's rehearsal tests those patches or
a PVL data migration.

For an OSS patch comparison, record the effective Cargo features (exclude
`enterprise` and `exchange`) and the digest of the tested archive. Track source
inspection, wire behavior on that archive and restore/reopen results separately.
A clean patch application or a CLI parser check is not behavioral parity. For
registry extensions, verify stable property IDs **and positional encoding**: set
a mix of true and false values, reopen the store, and query each property. An
all-true fixture cannot detect swapped fields.

## The 0.16.27 bridge and 1.2.1 target

Abird's source comparison (`21e6b5134`) reviewed the same 15 patches; its two
stock wire-test artifacts included enterprise code. These are candidates to
**test**, not patches to retire:

| Patch behavior                                           | What to establish on the exact OSS artifact                                                                                                       |
| -------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| OpenTelemetry vendoring                                  | Build the bridge's unmodified lock; the v1 exporter has no SDK-fork rewrite. Verify the collector output separately.                              |
| IMAP STARTTLS/SASL, IDLE/NOOP, unlimited quota           | Check pre-TLS policy, selected vs. unselected mailbox updates, and the unlimited-quota reply separately. Both targets still differ in some cases. |
| IMAP STORE ordering                                      | The bridge waits only in certain command batches; v1 waits generally. Test command ordering on each.                                              |
| LDAP bind DN                                             | Neither stock target supplies the local application-scoped bind template. Keep it if that binding is required.                                    |
| DMARC/SPF                                                | The upstream trigger is similar, but its generated input differs. Compare SMTP decisions and reports.                                             |
| Default calendar label and floating-time summary         | Account suffixes and floating vs. explicit UTC/offset labels are separate behaviors.                                                              |
| iMIP MIME/trust and scheduling `mailto:`                 | Test MIME compatibility, sender trust and address normalization independently. A compatible display does not establish delivery policy.           |
| Organizer attendee export, CN and snapshot deduplication | Test outbound recipient data, stored display names and stored state separately; a deduplicated UI is not a deduplicated snapshot.                 |
| Represented replies / HTTP RSVP                          | Qualify legitimate represented replies separately from address lookup and recurrence behavior.                                                    |

Qualify the 0.16.27 bridge on a disposable restored 0.16 store. Qualify the
matching OSS migration reader separately, migrating a copy into a **new** store;
boot and reopen that store with OSS 1.2.1. Inventory custom fields and
references on both sides. A successful bridge reopen, CLI scenario or
source-level comparison does not qualify the reader or the target. No pin, patch
or running service changes as a result of this comparison.
