"""Reconcile the fields GoatCounter 2.7's db CLI cannot manage declaratively."""

import fcntl
import json
import os
from pathlib import Path
import secrets
import sqlite3
import stat
import sys
import tempfile

import bcrypt


TOKEN_PREFIX = "managed:pageviews:"
COUNT_PERMISSION = 2  # GoatCounter APIPermCount
COLLECT_NOTHING = 1  # GoatCounter distinguishes no flags from unset/defaults.
COLLECT_LANGUAGE = 64  # GoatCounter v2.7.0 CollectLanguage
COLLECT_HITS = 256  # CollectHits: individual pageviews for CSV export, not Sessions.


def ensure_admin(db, owner_id, email, password):
    user = db.execute(
        "SELECT * FROM users WHERE site_id=? AND lower(email)=lower(?)", (owner_id, email)
    ).fetchone()
    if user is None or user["totp_enabled"]:
        raise ValueError("Managed owner requires an existing password-based account.")
    other_managers = db.execute(
        """SELECT 1 FROM users WHERE site_id=? AND user_id<>?
           AND json_extract(access, '$.all') IN ('*', 'a', 's') LIMIT 1""",
        (owner_id, user["user_id"]),
    ).fetchone()
    if other_managers:
        raise ValueError("Review and demote other native GoatCounter managers before enabling shared administration.")
    if json.loads(user["access"]) != {"all": "*"} or not user["email_verified"]:
        db.execute(
            """UPDATE users SET access='{"all":"*"}', email_verified=1, email_token=NULL
               WHERE user_id=?""", (user["user_id"],)
        )
    try:
        matches = bcrypt.checkpw(password, user["password"] or b"")
    except ValueError:
        matches = False
    if not matches:
        db.execute(
            """UPDATE users SET password=?, login_token=NULL, csrf_token=NULL,
               login_request=NULL, reset_at=NULL, updated_at=CURRENT_TIMESTAMP WHERE user_id=?""",
            (bcrypt.hashpw(password, bcrypt.gensalt(rounds=10)), user["user_id"]),
        )
    return user["user_id"]


def ensure_token(db, owner_id, user_id, name, report_id):
    rows = db.execute(
        "SELECT * FROM api_tokens WHERE site_id=? AND user_id=? AND name=?",
        (owner_id, user_id, name),
    ).fetchall()
    if len(rows) > 1:
        raise ValueError(f"Duplicate managed GoatCounter token: {name}")
    scope = json.dumps([report_id])
    if not rows:
        token = secrets.token_hex(32)
        db.execute(
            """INSERT INTO api_tokens(site_id, user_id, name, token, permissions, sites, created_at)
               VALUES (?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)""",
            (owner_id, user_id, name, token, str(COUNT_PERMISSION), scope),
        )
        return token
    row = rows[0]
    if int(row["permissions"]) != COUNT_PERMISSION or json.loads(row["sites"]) != [report_id]:
        # An existing bearer must never silently acquire access to another dataset.
        token = secrets.token_hex(32)
        db.execute(
            "UPDATE api_tokens SET permissions=?, sites=?, token=? WHERE api_token_id=?",
            (str(COUNT_PERMISSION), scope, token, row["api_token_id"]),
        )
        return token
    return row["token"]


def reconcile_collection(db, report_id, language, individual_pageviews):
    if language is None and individual_pageviews is None:
        return
    collect = db.execute(
        "SELECT json_extract(settings, '$.collect') FROM sites WHERE site_id=?", (report_id,)
    ).fetchone()[0]
    if type(collect) is not int or not 0 < collect <= 65535:
        raise ValueError("Unexpected GoatCounter collection settings.")
    flags = collect & ~COLLECT_NOTHING
    for bit, enabled in ((COLLECT_LANGUAGE, language), (COLLECT_HITS, individual_pageviews)):
        if enabled is not None:
            flags = flags | bit if enabled else flags & ~bit
    desired = flags or COLLECT_NOTHING
    if desired != collect:
        db.execute(
            "UPDATE sites SET settings=json_set(settings, '$.collect', ?) WHERE site_id=?",
            (desired, report_id),
        )


def reconcile(db, spec, password):
    owner = spec["ownerSite"]
    row = db.execute(
        "SELECT site_id FROM sites WHERE lower(cname)=lower(?) AND parent IS NULL AND state='a'",
        (owner,),
    ).fetchone()
    if row is None:
        raise ValueError("GoatCounter private owner site is missing.")
    owner_id = row["site_id"]
    user_id = ensure_admin(db, owner_id, spec["adminEmail"], password)
    db.execute(
        """UPDATE sites SET settings=json_set(settings, '$.public', 'private')
           WHERE site_id=? AND json_extract(settings, '$.public') IS NOT 'private'""",
        (owner_id,),
    )
    files = {}
    desired = set()
    for name, site in spec["sites"].items():
        report = db.execute(
            "SELECT site_id FROM sites WHERE lower(cname)=lower(?) AND parent=? AND state='a'",
            (site["siteHost"], owner_id),
        ).fetchone()
        if report is None:
            raise ValueError(f"GoatCounter report {name} is missing or belongs to another account.")
        report_id = report["site_id"]
        db.execute(
            """UPDATE sites SET settings=json_set(settings, '$.public', 'public')
               WHERE site_id=? AND json_extract(settings, '$.public') IS NOT 'public'""",
            (report_id,),
        )
        reconcile_collection(
            db, report_id, spec.get("collectLanguage"), site.get("collectIndividualPageviews")
        )
        label = TOKEN_PREFIX + name
        desired.add(label)
        files[Path(site["apiKeyFile"])] = ensure_token(db, owner_id, user_id, label, report_id)

    for row in db.execute(
        "SELECT api_token_id, name FROM api_tokens WHERE site_id=? AND user_id=? AND name GLOB ?",
        (owner_id, user_id, TOKEN_PREFIX + "*"),
    ).fetchall():
        if row["name"] not in desired:
            db.execute("DELETE FROM api_tokens WHERE api_token_id=?", (row["api_token_id"],))
    return files


def publish(path, token):
    data = (token + "\n").encode()
    try:
        info = path.lstat()
        if (stat.S_ISREG(info.st_mode) and stat.S_IMODE(info.st_mode) == 0o400
                and info.st_uid == os.geteuid() and path.read_bytes() == data):
            return
    except FileNotFoundError:
        pass
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".goatcounter-", delete=False) as out:
        try:
            os.fchmod(out.fileno(), 0o400)
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
            os.replace(out.name, path)
        finally:
            Path(out.name).unlink(missing_ok=True)


def main():
    spec = json.loads(Path(sys.argv[1]).read_text())
    password = Path(spec["passwordFile"]).read_bytes().removesuffix(b"\n")
    try:
        password.decode("utf-8")
    except UnicodeDecodeError:
        raise ValueError("GoatCounter password must be UTF-8.") from None
    if not 8 <= len(password) <= 50 or any(c in password for c in (b"\n", b"\r", b"\0")):
        raise ValueError("GoatCounter requires a single UTF-8 password of 8 to 50 bytes.")
    if sys.argv[2:] == ["--check-password"]:
        return
    # Run as root inside the service's user namespace. SQLite carries the database's
    # mapped owner through to its journal, SHM and WAL; exports belong to the host service user.
    path = Path(spec["database"])
    # Serialize SQL commit and file publication together across simultaneous retries.
    directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX)
        db = sqlite3.connect(path.as_uri() + "?mode=rw", uri=True, timeout=30)
        try:
            db.row_factory = sqlite3.Row
            with db:
                db.execute("BEGIN IMMEDIATE")
                files = reconcile(db, spec, password)
        finally:
            db.close()
        for path, token in files.items():
            publish(path, token)
    finally:
        os.close(directory)


if __name__ == "__main__":
    main()
