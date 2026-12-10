# Shared PostgreSQL allocations

The cluster administrator reviews database allocations and connection admission.
Applications own their internal schema, migrations, and grants to their own
admitted identities. File names organize declarations; only attribute keys name
databases and roles.

```nix
{
  databases = {
    outline = {
      owner = "outline";
      connections.outline.from.services = ["outline"];
    };
    reporting = {
      owner = "report_owner";
      schemas.events.owner = "report_owner";
      connections.report_owner.from.services = ["reporting"];
      connections.report_reader.from.services = ["grafana"];
      grants.report_reader.select = ["events.daily_totals"];
    };
  };
}
```

Explicitly import fragments and pass them to `ab.services.postgres.compile` with
the deployment service registry. Duplicate database declarations fail. A role
may connect to multiple explicitly declared databases. Ownership and connection
roles are independent: ownership roles without admissions are NOLOGIN. One
owner/login is enough for a self-migrating application. Additional schemas,
logins and roles are optional; no implicit suffixes or runtime-access modes.
Ordinary roles have no cluster superuser, role-creation, database-creation,
replication or RLS-bypass rights. The allocator refuses role membership drift. A
database owner can administer and drop its own database; use an independent
NOLOGIN owner plus allocated schemas when that authority is undesirable.

## Authentication

All generated network rules require TLS. `auth.method` defaults to `cert`; the
certificate CN must match the SQL role. Set `auth.identity` to an exact
different CN for a generated pg_ident map. Credentials are issued/delivered
through the deployment's existing certificate and secret infrastructure.

| Declaration                                                                     | PostgreSQL method                                                    |
| ------------------------------------------------------------------------------- | -------------------------------------------------------------------- |
| `auth.method = "cert";`                                                         | Identity-bound client certificate                                    |
| `auth.method = "trust"; auth.clientcert = "verify-ca";`                         | Explicit CA-only trust, limited to the declared database/role/source |
| `auth.method = "scram-sha-256"; auth.passwordFile = "/run/agenix/my-password";` | Dedicated password                                                   |
| SCRAM plus `auth.clientcert = "verify-full";`                                   | Both password and matching certificate CN                            |
| SCRAM plus `auth.clientcert = "verify-ca";`                                     | Password plus trusted CA certificate                                 |

`passwordUrlFile` accepts an existing runtime PostgreSQL URL credential in place
of a password file, with the approved role and database checked. The server
never receives a plaintext password in SQL or command arguments. Multiple
admissions for one role must agree on its password source. PostgreSQL 18 accepts
`map` with `cert`, but not with SCRAM plus `clientcert=verify-full`; use the
actual SQL role as the latter certificate CN.

Cluster-wide operator connections are separate explicit policy:
`clusterConnections.postgres = { databases = "all"; from.services =
["postgres-admin"]; auth.method = "cert"; };`.
The cluster owns those roles and credentials, not the application allocator. A
list of database names is also supported. The compiler emits approved global and
database-specific rules before managed role/database denials; the host owns the
local admin and legacy fallback rules. Source services resolve to their
placement addresses, not individual authenticated application identities.

Existing hand-authored application fragments under the PostgreSQL host's `hba/`
directory retain their original import contract during migration. They render
after all managed admission/denial rules and before broad legacy trust. This
preserves deployed and independently developed applications without allowing old
fragments to bypass the managed boundary. Remove a fragment only after its
complete replacement has been qualified.

**Legacy limitation:** a CA-only global trust fallback permits certificate
holders to claim SQL roles, potentially including postgres on an unmanaged
database. It cannot be made equivalent to identity-specific authentication by
adding per-database denies alone. Do not distribute new production-scoped
certificates as an isolation boundary while an accessible broad fallback
remains. Inventory and migrate legacy clients to explicit identity-bound rules
first. This compatibility policy remains visible under the host's HBA directory.

## Reconciliation

`mkReconciler` consumes the normalized policy and runs from the administrator
container socket. It creates marked databases and roles idempotently, revokes
PUBLIC database access, reconciles CONNECT, optionally provisions namespaces and
extensions, and activates the approved logins. Fresh databases initially
disallow connections; app access opens only after setup. Existing unmarked
objects, conflicting owners, privileged or member roles and locale drift fail
closed; adoption/restore is an explicit DBA operation. Extensions missing in an
existing app-writable database require DBA maintenance rather than automatic
superuser extension installation there. An extension's declaration is an
allocation request, not a sandbox for a database owner.

`provision = false` reserves database and identity names without creating them,
or withdraws app admission from an existing managed allocation without dropping
data. Normal app enablement need not change its database allocation. Retiring an
allocation or role requires keeping its name in `reservedDatabases` /
`reservedRoles` in the cluster policy until explicit DBA retirement. Never
remove these reservations while the legacy fallback could admit the old
identity. HBA reload and SQL reconciliation are separate operations: verify both
before accepting a policy change.

The separate `--grants` phase reconciles centrally approved external table and
sequence grants after allocation and app migrations. The keys are admitted
non-owner roles; supported verbs are select, insert, update, delete and
sequenceUsage. A target is `schema.object` or `schema.*` (existing objects).
Rerun the phase after migrations for new wildcard objects. Internal app
privileges/default privileges remain app-owned. Removed central grants are
revoked using the database's managed grant inventory; missing targets fail after
revocation and retry independently of allocations. External roles must not own
objects in the target schema/database. As PostgreSQL object owners can change
SQL grants, this contract assumes the owning application respects approved
external access; independently untrusted applications require separate
databases. Database creation and reconciliation never drop databases, schemas,
tables, roles or extensions.

## Qualification

The routine `abird-postgres-policy` check evaluates the shared compiler fixture
(duplicate declarations, unsafe auth, unknown sources, credential presence,
reservations, mapping). Optional real PostgreSQL 18 rehearsal:

```sh
# Run in the repo's development environment with PostgreSQL 18, OpenSSL,
# Python with scramp, and the pinned Nixpkgs lib available as NIXPKGS_LIB.
fixture=$(mktemp tmp/postgres-policy.XXXXXX)
trap 'rm -f "$fixture"' EXIT
nix-instantiate --eval --strict --json --expr \
  "import ./ab/services/postgres/tests/fixture.nix { lib = import ${NIXPKGS_LIB:?}; credential = \"/run/test/postgres-password\"; }" > "$fixture"
python3 ab/services/postgres/tests/rehearse.py "$fixture"
```

The rehearsal starts only a disposable loopback cluster, creates synthetic
certificates/passwords, tests actual authentication and denials, and cleans up.
It does not run in routine repository checks.
