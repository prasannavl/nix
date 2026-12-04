# Kanidm 1.12.2: package and database upgrades are separate

`pkgs/ext/kanidm-server/sources.nix` pins the image and the host CLI together.
PVL exports the image through `pkgs/manifest.nix`; no tracked PVL host selects
that image, starts a Kanidm database, or selects the retired Gap3 CLI release.
`ab.services.kanidm.mkApplyScript` still requires a caller-supplied
`kanidmPackage`. Updating the package is not evidence about any deployed DB. A
downstream deployment following this package must hold its **image and CLI** at
its last verified revision until it has cleared the gates below.

## Required bridge for a 1.10.4 database

Do not start 1.12.2 on level 14. [The 1.12.2 migration gate][gate] requires at
least level 15 for an existing database (`MG0008SkipUpgradeAttempted`). Split
the rollout into **1.10.4 / level 14 → 1.11.2 / level 15 → 1.12.2 / level 16**.
Version tags, a successful build and another site's rollout do not establish the
local domain level.

For the intermediate image and matching CLI, source commit `02734b776` has the
complete `kanidm-server` record. To reproduce the bridge in a consumer release:

- Image:
  `docker.io/kanidm/server:1.11.2@sha256:e45f00bd354c1fc1c06a4be484b4e87b094c431e78280f1d19e911815e63efb5`;
  Nix image hash `sha256-0i91rk+x7K0DP8HKjdrxzg+lIzSwgHnLHDEjhvnbNQU=`; upstream
  commit `547933867e87da737e79d26942dc9261adaa5ee9`. Retain any UI layer used by
  the consumer.
- CLI: `v1.11.2`, `kanidm_1_11` on unstable (Rust ≥ 1.96), vendor name `kanidm`,
  source `sha256-W7LkbHu2jS5pB63eTvmKsypOzL/bzm/5ssnzlpME6jc=`, cargo
  `sha256-pn1g0sesG9YtFf/qUvrSHW/m+2rHEyeZGzW1V5XRT+Y=`.

## Gate each hop independently

1. Identify the running image by digest, the matching CLI, and the actual domain
   level (`kanidmd domain show`). On the source instance require
   `kanidmd domain upgrade-check` to pass. Build and retain **both** release
   pairs and the old configuration/generation before touching state.
2. Quiesce writes; take a consistent pre-hop backup. For offline native
   `kanidmd database backup`, stop the server first. Keep the `.json.gz` suffix
   for compressed exports. Protect the backup and test restoring it into a clean
   isolated volume with the exact version that made it. Keep that rollback copy
   separate from the copy used to rehearse the forward migration.
3. Run the target's `configtest` and rehearse the hop on the restored copy;
   verify domain level, matching CLI login, owned-state verification, OIDC
   sign-in, LDAPS bind, and any custom UI the deployment uses. Only then
   schedule the cutover. Refresh the backup if writes resumed.
4. After cutover, check the **real instance** against those same conditions,
   including a second reconciliation with no unexpected writes and the next
   scheduled backup. Do not begin the second hop until level 15 is observed, a
   **fresh 1.11.2 backup** has been restore-tested, and upgrade-check passes.
5. If a hop fails: stop the new server, restore the pre-hop backup into a clean
   volume with its originating image, then switch back to that release pair.
   Never run the old binary on a migrated volume. A generation rollback alone
   does not revert the database.

## SCIM create: reverse-port candidate

`500fbbed1` fixes the read shape, not first creation. At Kanidm `v1.12.2`
(`dc87d9a14a3ebbf041240b9d908b877d789bd59e`):

- `server/core/src/https/v1_scim.rs::scim_application_post` accepts a generic
  JSON attribute map. In `server/lib/src/server/scim.rs`,
  `ScimCreateEvent::try_from` sends each attribute through
  `resolve_scim_json_post`. The level-16 `linked_group` syntax is
  `ReferenceUuid`, not `ReferenceUuidN`.
- `server/lib/src/valueset/uuid.rs::ValueSetRefer::from_scim_json_put`
  deserializes **one** `ScimReference` (`proto/src/scim_v1/client.rs`).
  `{ "value": "team" }` selects the string value branch; an array does not
  match. The resolver in
  `server/lib/src/server/mod.rs::resolve_valueset_intermediate` calls
  `name_to_uuid`. The group must exist; its UUID need not be in the declaration.
  At `v1.10.4` and `v1.11.2` the reference parser in the same `uuid.rs` wraps an
  object in an array before resolving it, so no version switch is needed.
- The v1 PUT is a different endpoint: `service_account_id_put_attr` in
  `server/core/src/https/v1.rs` takes `Json<Vec<String>>`. Leave that payload as
  `["team"]`.

The one-line POST change in `ab/services/kanidm/helper.sh` and its request-body
fixture in `ab/services/kanidm/tests/test_helper.py` are candidates to carry
back together. An offline Rust probe using the exact `v1.12.2` reference adapter
and vendored dependencies decoded the name-only object and UUID-only object into
their respective branches and rejected `["team"]`. Resolution was checked in
source; neither test starts a server or proves authorization.

[gate]: https://github.com/kanidm/kanidm/blob/v1.12.2/server/lib/src/server/migrations.rs#L150-L162
