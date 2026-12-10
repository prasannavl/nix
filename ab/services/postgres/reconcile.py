"""Reconcile reviewed PostgreSQL allocations via an administrator-only socket."""

import base64
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import sys
from urllib.parse import unquote, urlsplit

from scramp import ScramMechanism


MARKER = "abird postgres managed v1"
PENDING = MARKER + ":pending"
QUIET = """
SET standard_conforming_strings = on;
SET log_statement = 'none';
SET log_min_error_statement = 'panic';
SET log_error_verbosity = 'terse';
SET search_path = pg_catalog;
"""


def ident(value):
    return '"' + value.replace('"', '""') + '"'


def literal(value):
    return "'" + value.replace("'", "''") + "'"


def secret(spec, role):
    path = spec["passwordFile"] or spec["passwordUrlFile"]
    value = Path(path).read_text().removesuffix("\n")
    if spec["passwordUrlFile"]:
        url = urlsplit(value)
        if (
            url.scheme != "postgresql"
            or unquote(url.username or "") != role
            or url.path != "/" + spec["database"]
            or not url.hostname
            or not url.password
        ):
            raise ValueError("database URL does not match approved identity")
        value = unquote(url.password, errors="strict")
    if not value or any(c in value for c in "\r\n\0"):
        raise ValueError("invalid password credential")
    return value


def verifier(password, previous):
    salt, iterations = None, 4096
    if previous and previous.startswith("SCRAM-SHA-256$"):
        cost, encoded = previous.split("$")[1].split(":")
        iterations, salt = int(cost), base64.b64decode(encoded, validate=True)
        if not 4096 <= iterations <= 1_000_000 or not salt:
            raise ValueError("unsupported SCRAM parameters")
    salt, stored, server, cost = ScramMechanism("SCRAM-SHA-256").make_auth_info(
        password, iteration_count=iterations, salt=salt
    )

    def b64(value):
        return base64.b64encode(value).decode("ascii")

    return f"SCRAM-SHA-256${cost}:{b64(salt)}${b64(stored)}:{b64(server)}"


class Postgres:
    def __init__(self, command):
        self.command = command

    def args(self, database):
        return self.command + ["-XqAtw", "-v", "ON_ERROR_STOP=1", "-U", "postgres", "-d", database]

    def sql(self, database, sql, phase):
        result = subprocess.run(
            self.args(database),
            input=QUIET + sql + "\n",
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            check=False,
        )
        if result.returncode:
            # SQL and libpq errors can contain secret values; do not replay them.
            raise RuntimeError(f"{database}: {phase}")
        return result.stdout.strip()

    def json(self, database, sql, phase):
        return json.loads(self.sql(database, sql, phase))

    @contextmanager
    def lock(self):
        with subprocess.Popen(
            self.args("postgres"),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
        ) as session:
            try:
                session.stdin.write(
                    "DO $$ BEGIN IF current_user <> 'postgres' OR inet_client_addr() IS NOT NULL "
                    "OR NOT (SELECT rolsuper FROM pg_roles WHERE rolname=current_user) "
                    "THEN RAISE EXCEPTION 'local administrator required'; END IF; END $$;\n"
                    "SELECT pg_advisory_lock(hashtextextended('abird.postgres.reconcile', 0));\n"
                    "\\echo ready\n"
                )
                session.stdin.flush()
                if not any(line.strip() == "ready" for line in session.stdout):
                    raise RuntimeError("administrator socket or allocation lock unavailable")
                yield
            finally:
                session.stdin.close()


def cluster_state(pg, policy):
    # Do not return unrelated roles' password verifiers to the reconciler.
    active = "ARRAY[" + ",".join(literal(role) for role in policy["roles"]) + "]::text[]"
    return pg.json(
        "postgres",
        f"""SELECT json_build_object(
          'roles', COALESCE((SELECT json_object_agg(rolname, json_build_object(
             'marker', shobj_description(oid, 'pg_authid'),
             'password', CASE WHEN rolname::text = ANY({active}) THEN rolpassword END, 'login', rolcanlogin,
             'elevated', rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls,
             'membership', EXISTS (SELECT FROM pg_auth_members m WHERE m.roleid=r.oid OR m.member=r.oid)))
             FROM pg_authid r), '{{}}'),
          'databases', COALESCE((SELECT json_object_agg(datname,json_build_object(
             'marker', shobj_description(oid, 'pg_database'),
             'owner', pg_get_userbyid(datdba), 'open', datallowconn,
             'collate', datcollate, 'ctype', datctype))
             FROM pg_database), '{{}}'));""",
        "inspect cluster inventory",
    )


def managed(marker):
    return marker == MARKER or (marker or "").startswith(MARKER + ":")


def reconcile_roles(pg, policy, state):
    statements = []
    passwords = {}
    for role, spec in policy["roles"].items():
        existing = state["roles"].get(role)
        if existing and (
            existing["marker"] != MARKER or existing["elevated"] or existing["membership"]
        ):
            raise RuntimeError(f"refusing conflicting or privileged role {role}")
        for db, old in state["databases"].items():
            if old["owner"] == role and (
                db not in policy["databases"] or policy["databases"][db]["owner"] != role
            ):
                raise RuntimeError(f"{role} owns an unapproved database {db}")
        if not existing:
            statements += [
                f"CREATE ROLE {ident(role)} NOLOGIN;",
                f"COMMENT ON ROLE {ident(role)} IS {literal(MARKER)};",
            ]
        password = spec["password"]
        passwords[role] = (
            verifier(secret(password, role), existing["password"] if existing else None)
            if password
            else None
        )
    # Preserve allocations/identities explicitly reserved after retirement.
    for role, existing in state["roles"].items():
        if existing["marker"] == MARKER and role not in policy["roles"]:
            if role not in policy["managedRoles"]:
                raise RuntimeError(f"retain reservation for previously managed role {role}")
            statements.append(f"ALTER ROLE {ident(role)} NOLOGIN PASSWORD NULL;")
            statements.append(
                f"SELECT pg_terminate_backend(pid) FROM pg_stat_activity "
                f"WHERE usename={literal(role)} AND backend_type='client backend';"
            )
    for db, existing in state["databases"].items():
        if managed(existing["marker"]) and db not in policy["managedDatabases"]:
            raise RuntimeError(f"retain reservation for previously managed database {db}")
    pg.sql("postgres", "BEGIN;\n" + "\n".join(statements) + "\nCOMMIT;", "reconcile roles")
    return passwords


def approved_roles(policy, db, spec):
    result = set(spec["connections"]) if spec["provision"] else set()
    for connection in policy["globalConnections"]:
        targets = connection["database"]
        if targets == "all" or db in targets.split(","):
            result.add(connection["role"])
    return result | {"postgres"}


def reconcile_admission(pg, db, approved):
    database = ident(db)
    commands = [
        f"REVOKE ALL ON DATABASE {database} FROM PUBLIC CASCADE;",
        f"""SELECT format('REVOKE CONNECT ON DATABASE %I FROM %I CASCADE', datname, r.rolname)
           FROM pg_database d CROSS JOIN LATERAL aclexplode(COALESCE(d.datacl, acldefault('d',d.datdba))) a
           JOIN pg_roles r ON r.oid=a.grantee
           WHERE datname={literal(db)} AND a.privilege_type='CONNECT'
             AND r.rolname NOT IN ({','.join(literal(x) for x in sorted(approved))})
           \\gexec""",
    ]
    commands += [
        f"GRANT CONNECT ON DATABASE {database} TO {ident(role)};"
        for role in sorted(approved - {"postgres"})
    ]
    pg.sql("postgres", "BEGIN;\n" + "\n".join(commands) + "\nCOMMIT;", f"admit database {db}")
    pg.sql(
        "postgres",
        f"""SELECT pg_terminate_backend(pid) FROM pg_stat_activity
            WHERE datname={literal(db)} AND backend_type='client backend'
              AND usename NOT IN ({','.join(literal(x) for x in sorted(approved))});""",
        f"disconnect revoked database identities {db}",
    )


def reconcile_database(pg, policy, db, spec, old):
    owner = ident(spec["owner"])
    database = ident(db)
    if old:
        partial = not old["open"] and old["marker"] is None
        if old["owner"] != spec["owner"] or not (managed(old["marker"]) or partial):
            raise RuntimeError(f"refusing conflicting database {db}")
        if spec["locale"] and (old["collate"] != spec["locale"] or old["ctype"] != spec["locale"]):
            raise RuntimeError(f"database locale differs from declaration: {db}")
        pending = partial or old["marker"] == PENDING
        if not pending and not old["open"]:
            raise RuntimeError(f"database closed by administrator: {db}")
    else:
        pending = True
        locale = f" LOCALE_PROVIDER libc LOCALE {literal(spec['locale'])}" if spec["locale"] else ""
        pg.sql(
            "postgres",
            f"CREATE DATABASE {database} OWNER {owner} TEMPLATE template0 ALLOW_CONNECTIONS false{locale};",
            f"create database {db}",
        )

    if pending:
        # Resume interrupted creation without exposing the initial PUBLIC/owner
        # CONNECT defaults. No application login enters before setup completes.
        pg.sql(
            "postgres",
            f"""BEGIN;
            REVOKE ALL ON DATABASE {database} FROM PUBLIC CASCADE;
            REVOKE CONNECT ON DATABASE {database} FROM {owner} CASCADE;
            COMMENT ON DATABASE {database} IS {literal(PENDING)};
            ALTER DATABASE {database} ALLOW_CONNECTIONS true;
            COMMIT;""",
            f"prepare private allocation {db}",
        )

    commands = ["REVOKE ALL ON SCHEMA public FROM PUBLIC;"] if pending else []
    for schema, entry in spec["schemas"].items():
        schema_owner = entry["owner"]
        current = pg.sql(
            db,
            f"SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname={literal(schema)};",
            f"inspect schema {schema}",
        )
        if not current:
            commands.append(f"CREATE SCHEMA {ident(schema)} AUTHORIZATION {ident(schema_owner)};")
        elif current != schema_owner:
            if schema == "public" and current == "pg_database_owner" and pending:
                commands.append(f"ALTER SCHEMA public OWNER TO {ident(schema_owner)};")
            else:
                raise RuntimeError(f"conflicting schema owner: {db}.{schema}")
    installed = set(pg.json(db, "SELECT COALESCE(json_agg(extname),'[]') FROM pg_extension;", "inspect extensions"))
    for ext in spec["extensions"]:
        if ext not in installed:
            if not pending:
                # Do not execute superuser extension installation against an
                # existing application-writable schema automatically.
                raise RuntimeError(f"install reviewed extension through DBA maintenance: {db}/{ext}")
            commands.append(f"CREATE EXTENSION {ident(ext)};")
    if commands:
        pg.sql(db, "BEGIN;\nSET LOCAL search_path = public, pg_catalog;\n" + "\n".join(commands) + "\nCOMMIT;", "allocate schemas and extensions")

    reconcile_admission(pg, db, approved_roles(policy, db, spec))
    if pending:
        pg.sql("postgres", f"COMMENT ON DATABASE {database} IS {literal(MARKER)};", "complete allocation")

def reconcile_grants(pg, policy, db, spec, marker):
    # Track centrally managed external identities, not the app's own grants.
    previous = json.loads(marker.removeprefix(MARKER + ":")) if marker and marker.startswith(MARKER + ":") else []
    if not isinstance(previous, list) or any(role not in policy["managedRoles"] for role in previous):
        raise RuntimeError(f"unrecognized managed grant inventory: {db}")
    roles = sorted(set(previous) | set(spec["grants"]))
    if not roles:
        return
    schemas = pg.json(
        db,
        """SELECT COALESCE(json_agg(nspname), '[]') FROM pg_namespace
           WHERE nspname NOT LIKE 'pg\\_%' AND nspname <> 'information_schema';""",
        "inspect namespaces",
    )
    present = set(pg.json(db, "SELECT json_agg(rolname) FROM pg_roles;", "inspect grant identities"))
    commands = []
    for role in roles:
        if role not in present:
            continue
        r = ident(role)
        owned = pg.sql(db, f"""SELECT EXISTS (
          SELECT FROM pg_class WHERE relowner=(SELECT oid FROM pg_roles WHERE rolname={literal(role)})
          UNION ALL SELECT FROM pg_namespace WHERE nspowner=(SELECT oid FROM pg_roles WHERE rolname={literal(role)})
        );""", "verify external role ownership")
        if owned == "t":
            raise RuntimeError(f"external grant role owns objects: {db}/{role}")
        for schema in schemas:
            ns = ident(schema)
            commands += [
                f"REVOKE ALL ON ALL TABLES IN SCHEMA {ns} FROM {r} CASCADE;",
                f"REVOKE ALL ON ALL SEQUENCES IN SCHEMA {ns} FROM {r} CASCADE;",
                f"REVOKE ALL ON SCHEMA {ns} FROM {r} CASCADE;",
            ]
    # Commit revocations before attempting grants; absent objects cannot retain stale grants.
    pg.sql(db, "BEGIN;\n" + "\n".join(commands) + "\nCOMMIT;", "revoke centrally managed object grants")
    commands = []
    for role, grants in spec["grants"].items():
        for verb, objects in grants.items():
            privilege = "USAGE" if verb == "sequenceUsage" else verb.upper()
            kind = "SEQUENCE" if verb == "sequenceUsage" else "TABLE"
            for target in objects:
                schema, obj = target.split(".")
                commands.append(f"GRANT USAGE ON SCHEMA {ident(schema)} TO {ident(role)};")
                subject = (
                    f"ALL {kind}S IN SCHEMA {ident(schema)}"
                    if obj == "*"
                    else f"{kind} {ident(schema)}.{ident(obj)}"
                )
                commands.append(f"GRANT {privilege} ON {subject} TO {ident(role)};")
    # Record the new inventory only after successful reconciliation. Wildcards
    # cover existing objects; apps re-run this phase after migrations.
    metadata = MARKER + ":" + json.dumps(sorted(spec["grants"]), separators=(",", ":"))
    commands.append(f"COMMENT ON DATABASE {ident(db)} IS {literal(metadata)};")
    pg.sql(db, "BEGIN;\n" + "\n".join(commands) + "\nCOMMIT;", "apply approved object grants")


def reconcile(pg, policy, grants_only=False):
    with pg.lock():
        state = cluster_state(pg, policy)
        if not grants_only:
            passwords = reconcile_roles(pg, policy, state)
            for db, spec in policy["databases"].items():
                if spec["provision"]:
                    reconcile_database(pg, policy, db, spec, state["databases"].get(db))
                elif db in state["databases"] and managed(state["databases"][db]["marker"]):
                    reconcile_admission(pg, db, approved_roles(policy, db, spec))
            for db in policy["managedDatabases"]:
                if db not in policy["databases"] and db in state["databases"] and managed(state["databases"][db]["marker"]):
                    reconcile_admission(pg, db, approved_roles(policy, db, {"provision": False}))
            statements = []
            for role, spec in policy["roles"].items():
                old = state["roles"].get(role)
                desired = passwords[role]
                if not old or old["password"] != desired or old["login"] != spec["login"]:
                    password = literal(desired) if desired else "NULL"
                    login = "LOGIN" if spec["login"] else "NOLOGIN"
                    statements.append(f"ALTER ROLE {ident(role)} {login} PASSWORD {password};")
            pg.sql("postgres", "BEGIN;\n" + "\n".join(statements) + "\nCOMMIT;", "activate approved logins")
        else:
            for db, spec in policy["databases"].items():
                if spec["provision"]:
                    old = state["databases"].get(db)
                    if not old or not managed(old["marker"]) or old["marker"] == PENDING:
                        raise RuntimeError(f"database not allocated: {db}")
                    reconcile_grants(pg, policy, db, spec, old["marker"])


def main():
    index = sys.argv.index("--")
    args = sys.argv[1:index]
    policy = json.loads(Path(args[0]).read_text())
    if args[1:] not in ([], ["--grants"]):
        raise ValueError("invalid reconciliation phase")
    reconcile(Postgres(sys.argv[index + 1 :]), policy, args[1:] == ["--grants"])


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as error:
        sys.exit(f"PostgreSQL reconciliation failed: {error}")
    except Exception:
        # Parsing/driver exceptions may contain secret input. Do not log them.
        sys.exit("PostgreSQL reconciliation failed: invalid inventory, credential or runtime input")
