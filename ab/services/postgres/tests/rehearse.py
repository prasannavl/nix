"""Optional real PostgreSQL/TLS rehearsal; consumes fixture.nix JSON only."""

import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import tempfile

RECONCILER = Path(__file__).resolve().parents[1] / "reconcile.py"


def run(*args, **kwargs):
    return subprocess.run(args, text=True, check=True, stdout=subprocess.PIPE, **kwargs).stdout.strip()


def main(policy):
    # All credentials, certificates, processes and databases are disposable.
    with tempfile.TemporaryDirectory(prefix="postgres-policy.", dir="tmp") as directory:
        root = Path(directory).resolve()
        password = secrets.token_urlsafe(32)
        credential = root / "password"
        credential.write_text(password + "\n")
        credential.chmod(0o600)
        for name, role in policy["roles"].items():
            spec = role["password"]
            if spec and spec["passwordUrlFile"]:
                url = root / f"{name}-url"
                url.write_text(f"postgresql://{name}:{password}@localhost/{spec['database']}?sslmode=verify-full\n")
                url.chmod(0o600)
                spec["passwordUrlFile"] = str(url)
            elif spec:
                spec["passwordFile"] = str(credential)
        inventory = root / "inventory.json"

        def save():
            inventory.write_text(json.dumps(policy))

        save()
        run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-subj", "/CN=fixture CA", "-keyout", str(root/"ca.key"),
            "-out", str(root/"ca.crt"), stderr=subprocess.DEVNULL)

        def issue(name, subject, server=False):
            key, csr, cert = (root / f"{name}.{ext}" for ext in ["key", "csr", "crt"])
            run("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes",
                "-subj", f"/CN={subject}", "-keyout", str(key), "-out", str(csr),
                stderr=subprocess.DEVNULL)
            command = ["openssl", "x509", "-req", "-in", str(csr), "-CA", str(root/"ca.crt"),
                       "-CAkey", str(root/"ca.key"), "-CAcreateserial", "-days", "1", "-out", str(cert)]
            if server:
                ext = root / "server.ext"
                ext.write_text("subjectAltName=DNS:localhost,IP:127.0.0.1\nextendedKeyUsage=serverAuth\n")
                command += ["-extfile", str(ext)]
            run(*command, stderr=subprocess.DEVNULL)
            key.chmod(0o600)

        issue("server", "localhost", True)
        issue("certapp", "certapp.fixture")
        issue("combined", "combinedapp")
        issue("admin", "admin.fixture")
        data = root / "data"
        run("initdb", "-D", str(data), "-U", "postgres", "--no-locale", "-E", "UTF8", "-A", "trust", "--no-sync")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = str(sock.getsockname()[1])
        base = ["psql", "-XqAtw", "-v", "ON_ERROR_STOP=1", "-p", port]
        admin = base + ["-h", str(root), "-U", "postgres", "-d", "postgres"]
        hba = root / "pg_hba.conf"
        ident = root / "pg_ident.conf"
        ident.write_text(policy["ident"] + "\n")
        def write_hba(legacy=False):
            hba.write_text("local all postgres trust\n" + policy["hba"] + "\n" +
                           ("hostssl all all 0.0.0.0/0 trust clientcert=verify-ca\n" if legacy else "") +
                           "host all all all reject\nlocal all all reject\n")
        write_hba()
        options = f"-h 127.0.0.1 -p {port} -k {root} -c ssl=on -c ssl_cert_file={root/'server.crt'} -c ssl_key_file={root/'server.key'} -c ssl_ca_file={root/'ca.crt'} -c hba_file={hba} -c ident_file={ident}"
        started = False
        try:
            try:
                run("pg_ctl", "-D", str(data), "-l", str(root/"postgres.log"), "-o", options, "-w", "start")
                started = True
            except subprocess.CalledProcessError:
                print((root/"postgres.log").read_text(), file=sys.stderr)
                raise

            def dba(sql):
                return run(*admin, "-c", sql)

            def reconcile(*phase):
                save()
                run(sys.executable, str(RECONCILER), str(inventory), *phase, "--", "psql", "-h", str(root), "-p", port)

            def connect(db, role, sql="SELECT current_user;", *, cert=None, pw=False, ssl=True, allowed=True):
                env = {key: value for key, value in os.environ.items() if not key.startswith("PG")}
                env.update(PGSSLMODE="verify-full" if ssl else "disable",
                           PGSSLROOTCERT=str(root/"ca.crt"), PGCONNECT_TIMEOUT="3",
                           PGSSLCERT=str(root/"absent.crt"), PGSSLKEY=str(root/"absent.key"))
                if cert:
                    env.update(PGSSLCERT=str(root/f"{cert}.crt"), PGSSLKEY=str(root/f"{cert}.key"))
                if pw:
                    env["PGPASSWORD"] = password
                result = subprocess.run(base + ["-h", "localhost", "-d", db, "-U", role, "-c", sql],
                                        env=env, text=True, capture_output=True)
                if (result.returncode == 0) != allowed:
                    raise AssertionError(f"unexpected admission {db}/{role}/{cert}: {result.stderr}")
                return result.stdout.strip()

            reconcile()
            assert dba("SELECT count(*) FROM pg_database WHERE datname='disabled';") == "0"
            assert dba("SELECT count(*) FROM pg_roles WHERE rolname='disabledapp';") == "0"
            assert connect("certdb", "certapp", cert="certapp") == "certapp"
            connect("certdb", "certapp", cert="combined", allowed=False)
            connect("passworddb", "passwordapp", pw=True)
            connect("passworddb", "passwordapp", pw=True, ssl=False, allowed=False)
            connect("otherdb", "passwordapp", pw=True)
            connect("certdb", "passwordapp", pw=True, allowed=False)
            connect("postgres", "passwordapp", pw=True, allowed=False)
            connect("combineddb", "combinedapp", cert="combined", pw=True)
            connect("combineddb", "combinedapp", cert="certapp", pw=True, allowed=False)
            connect("combineddb", "combinedapp", pw=True, allowed=False)
            connect("combineddb", "combinedapp", cert="combined", allowed=False)
            connect("trustdb", "trustapp", cert="certapp")
            connect("trustdb", "trustapp", allowed=False)
            connect("certdb", "postgres", cert="admin")
            connect("certdb", "postgres", cert="certapp", allowed=False)
            connect("passworddb", "passwordapp", "CREATE TABLE events.items(id int);", pw=True)
            connect("umami", "umami_owner", "CREATE TABLE public.sample(id int);", pw=True)
            connect("umami", "umami", "CREATE TABLE public.denied(id int);", pw=True, allowed=False)
            connect("umami", "umami", "SELECT * FROM public.sample;", pw=True, allowed=False)
            connect("umami", "umami_owner", "GRANT USAGE ON SCHEMA public TO umami; GRANT SELECT ON public.sample TO umami;", pw=True)
            connect("umami", "umami", "SELECT * FROM public.sample;", pw=True)
            connect("reporting", "reportowner", "CREATE TABLE public.totals(n int); INSERT INTO public.totals VALUES (7);", pw=True)
            reconcile("--grants")
            assert connect("reporting", "reader", "SELECT n FROM public.totals;", pw=True) == "7"
            connect("reporting", "reader", "INSERT INTO public.totals VALUES (8);", pw=True, allowed=False)

            old = dba("SELECT rolpassword FROM pg_authid WHERE rolname='passwordapp';")
            reconcile()
            assert dba("SELECT rolpassword FROM pg_authid WHERE rolname='passwordapp';") == old
            policy["databases"]["reporting"]["grants"] = {}
            reconcile("--grants")
            connect("reporting", "reader", "SELECT n FROM public.totals;", pw=True, allowed=False)
            # Legacy CA trust still works for unmanaged traffic, but does not
            # override generated rules or managed-database denials.
            dba("CREATE ROLE legacy LOGIN;")
            dba("CREATE DATABASE legacy;")
            write_hba(legacy=True)
            dba("SELECT pg_reload_conf();")
            connect("legacy", "legacy", cert="certapp")
            connect("certdb", "legacy", cert="certapp", allowed=False)
            connect("legacy", "certapp", cert="certapp", allowed=False)
            # Withdrawing an allocation leaves its database and disables its
            # admitted identities, even if the old HBA is still loaded.
            policy["databases"]["reporting"]["provision"] = False
            del policy["roles"]["reportowner"]
            del policy["roles"]["reader"]
            reconcile()
            assert dba("SELECT count(*) FROM pg_database WHERE datname='reporting';") == "1"
            connect("reporting", "reportowner", pw=True, allowed=False)
            print("PASS: real TLS certificate mapping, CA trust, SCRAM, combined auth, global admin, "
                  "cross-database isolation, schema ownership, grants/revocation, idempotent credentials")
        finally:
            if started:
                run("pg_ctl", "-D", str(data), "-m", "immediate", "-w", "stop")


if __name__ == "__main__":
    main(json.loads(Path(sys.argv[1]).read_text()))
