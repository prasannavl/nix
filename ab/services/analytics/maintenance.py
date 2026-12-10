"""Periodic log maintenance: native rotation, writer leases and reader cursors."""

import argparse
from contextlib import ExitStack
import errno
import fcntl
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import tempfile
import time

from log_reader import PREFIX_BYTES, ImportFailure, checked_log, cursor_source, file_identity, fingerprint, log_inventory, save


# Cooperative phase budgets within systemd's two-minute hard limit.
ROTATE_SECONDS = 25
REOPEN_SECONDS = 55
RETIRE_SECONDS = 90
PASS_SECONDS = 105


def expired(deadline):
    return deadline is not None and time.monotonic() >= deadline


def run_command(argv, *, deadline=None):
    timeout = 30 if deadline is None else min(30, deadline - time.monotonic())
    if timeout <= 0:
        return False
    try:
        return subprocess.run(
            argv, check=False, timeout=timeout, stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        ).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def state_for(fact, state_root):
    directory = state_root / fact["statePath"]
    try:
        state = json.loads((directory / "state.json").read_text())
        # Untagged generic readers supply their exact v1 identity as settings.
        source = cursor_source(fact["adapter"], fact["settings"]) if "adapter" in fact else fact["settings"]
        if (
            type(state["version"]) is not int
            or state["version"] != 1
            or state["source"] != source
            or not isinstance(state["cursors"], dict)
            or (state["pending"] is not None and not isinstance(state["pending"], dict))
        ):
            return None
        for cursor in state["cursors"].values():
            offset = cursor["offset"]
            observed = cursor.get("observed_size", offset)
            skipped = cursor.get("skipped", 0)
            if (
                type(offset) is not int or type(observed) is not int
                or type(skipped) is not int or skipped < 0
                or not 0 <= offset <= observed
            ):
                return None
        return state
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return None


def readers_consumed(stream, info, active, facts, state_root, locks):
    """All configured readers observed reopen and durably consumed this inode."""
    if not facts:
        return False  # A log-only source has no acknowledgement authority.
    identity = file_identity(info)
    prefix_size = min(info.st_size, PREFIX_BYTES)
    prefix = fingerprint(stream, prefix_size)
    for fact in facts:
        try:
            lock = locks.enter_context((state_root / fact["statePath"] / "lock").open("rb"))
            fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except OSError:
            return False
        state = state_for(fact, state_root)
        if state is None or state.get("active") != active or state.get("pending") is not None:
            return False
        cursor = state["cursors"].get(identity, {})
        if not (
            cursor.get("offset") == info.st_size
            and cursor.get("observed_size") == info.st_size
            and cursor.get("prefix_size") == prefix_size
            and cursor.get("prefix") == prefix
        ):
            return False
    return True


def inspect_rotation(path, active, facts, durable, state_root, reclaim, prune, *, deadline=None):
    """Return (removed, writer busy, proof failed). No writer PID scan."""
    try:
        info = path.lstat()
    except OSError:
        return False, False, True
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        return False, False, True
    # Nginx master may chown reopened logs to its mapped worker UID. Reclaim
    # only the already-renamed inode, under the producer's rootless account.
    if info.st_uid != os.geteuid():
        if not reclaim or not run_command(reclaim + [str(path)], deadline=deadline):
            return False, False, True
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as stream:
            opened = os.fstat(stream.fileno())
            if file_identity(opened) != file_identity(info):
                return False, False, True
            try:
                fcntl.fcntl(stream, fcntl.F_SETLEASE, fcntl.F_RDLCK)
            except OSError as error:
                if error.errno == errno.EAGAIN:
                    return False, True, False
                return False, False, True
            try:
                with ExitStack() as locks:
                    final = os.fstat(stream.fileno())
                    if not prune or (durable and not readers_consumed(stream, final, active, facts, state_root, locks)):
                        return False, False, False
                    current = path.lstat()
                    if (
                        file_identity(current) != file_identity(final)
                        or current.st_size != final.st_size
                        or fcntl.fcntl(stream, fcntl.F_GETLEASE) != fcntl.F_RDLCK
                    ):
                        return False, False, True
                    path.unlink()
                    directory = os.open(path.parent, os.O_DIRECTORY)
                    try:
                        os.fsync(directory)
                    finally:
                        os.close(directory)
                    return True, False, False
            finally:
                fcntl.fcntl(stream, fcntl.F_SETLEASE, fcntl.F_UNLCK)
    except OSError:
        return False, False, True


def create_active(path):
    # Recover a rename/create interruption, without replacing an existing file.
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o640)
    except FileExistsError:
        return
    with os.fdopen(fd, "wb") as stream:
        os.fchmod(stream.fileno(), 0o640)
        os.fsync(stream.fileno())
    directory = os.open(path.parent, os.O_DIRECTORY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)


def health(fact, state_root, *, deadline=None):
    state = state_for(fact, state_root)
    result = {"state_valid": 0, "pending": 0, "last_success_timestamp_seconds": 0}
    path = Path(fact["settings"]["logFile"])
    if state is not None:
        result["pending"] = int(state.get("pending") is not None)
    try:
        result["last_success_timestamp_seconds"] = int(
            (state_root / fact["statePath"] / "last-success").stat().st_mtime
        )
    except OSError:
        pass
    try:
        result["active_present"] = int(stat.S_ISREG(path.lstat().st_mode))
    except FileNotFoundError:
        result["active_present"] = 0
    except OSError:
        return result
    if not result["active_present"] or state is None:
        return result
    try:
        inventory = log_inventory(path)
        if path not in inventory:
            result["active_present"] = 0
            return result
        known = {identity for identity, _ in inventory.values()}
        cursors = state["cursors"]
        if state.get("active") not in known or any(
            cursor.get("observed_size", cursor["offset"]) > cursor["offset"]
            for identity, cursor in cursors.items() if identity not in known
        ):
            return result
        lag = skipped = 0
        for path, (identity, _) in inventory.items():
            if expired(deadline):
                return None
            cursor = cursors.get(identity, {})
            with checked_log(path, cursor, identity) as (_, size):
                lag += size - cursor.get("offset", 0)
                skipped += cursor.get("skipped", 0)
        result.update(state_valid=1, lag_bytes=lag, retained_skipped_records=skipped)
    except (OSError, ImportFailure, TypeError, ValueError):
        pass
    return result


def read_mapping(path):
    try:
        value = json.loads(path.read_text())
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def resume_after(items, after, key=lambda item: item):
    """Resume a stable ordered pass, wrapping once; missing cursors restart."""
    index = next((i + 1 for i, item in enumerate(items) if key(item) == after), 0)
    return items[index:] + items[:index]


def family_inventory(path):
    inventory = log_inventory(path)
    return inventory, inventory[path][0]


def update_admission(log, settings, retained_bytes):
    """Soft producer admission gate; never delete unread records."""
    if "pauseFile" not in log:
        return False
    marker = Path(log["pauseFile"])
    usage = os.statvfs(marker.parent)
    free = usage.f_bavail * usage.f_frsize
    paused = retained_bytes >= settings["maxBytes"] or free < settings["minFreeBytes"]
    if paused:
        try:
            fd = os.open(marker, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o644)
            os.close(fd)
        except FileExistsError:
            pass
    else:
        marker.unlink(missing_ok=True)
    return paused


def retire_family(name, log, facts, settings, state_root, acknowledged, prune,
                  after, deadline, now):
    path = Path(log["path"])
    try:
        inventory, active = family_inventory(path)
    except (OSError, ImportFailure, KeyError):
        print(f"Managed log {name}: inventory unavailable", file=sys.stderr)
        return False, False, False, after, []

    total = sum(info.st_size for _, info in inventory.values())
    blocked = 0
    proof_failed = False
    writer_busy = False
    # Deletion requires a safely inventoried active inode whose reopen was
    # signalled. The lease and all durable reader proofs still govern unlink.
    prune = prune and acknowledged.get(name) == active
    rotations = sorted(
        (entry for entry in inventory if entry != path),
        key=lambda entry: (inventory[entry][1].st_mtime_ns, entry.name),
    )
    deferred = False
    for rotated in resume_after(rotations, after, key=lambda entry: entry.name):
        if expired(deadline):
            deferred = True
            break
        _, info = inventory[rotated]
        eligible = prune and (
            now - info.st_mtime >= settings["retainSeconds"] or total >= settings["maxBytes"]
        )
        removed, writing, failed = inspect_rotation(
            rotated, active, facts, log["durable"] or bool(facts), state_root,
            settings["reclaim"], eligible, deadline=deadline,
        )
        after = rotated.name
        if removed:
            total -= info.st_size
        writer_busy |= writing
        proof_failed |= failed
        if eligible and not removed:
            blocked += 1

    # Refresh the reported size; the active log or a still-open rotation
    # may have grown during this pass.
    if expired(deadline):
        deferred = True
    else:
        try:
            total = sum(info.st_size for _, info in log_inventory(path).values())
        except (OSError, ImportFailure):
            proof_failed = True
    pressure = total > settings["maxBytes"]
    try:
        paused = update_admission(log, settings, total)
    except OSError:
        paused = True
        proof_failed = True
        print(f"Managed log {name}: cannot update telemetry admission", file=sys.stderr)
    if pressure or proof_failed:
        print(f"Managed log {name}: retention blocked or storage budget exceeded; unread files retained", file=sys.stderr)
    metrics = [
        (f"website_log_{key}", value, {"source": name})
        for key, value in {
            "retained_bytes": total,
            "budget_bytes": settings["maxBytes"],
            "budget_exceeded": int(pressure),
            "admission_paused": int(paused),
            "blocked_rotations": blocked,
            "proof_failed": int(proof_failed),
            "writer_busy": int(writer_busy),
            "retirement_deferred": int(deferred),
        }.items()
    ]
    return not (pressure or proof_failed), writer_busy, deferred, after if deferred else None, metrics


def maintain(settings, state_dir, state_root):
    state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    metrics = []
    ok = True
    now = time.time()
    logs = settings["logs"]
    consumers = settings["consumers"]
    with (state_dir / "maintenance.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        start = time.monotonic()
        rotate_deadline = start + ROTATE_SECONDS
        reopen_deadline = start + REOPEN_SECONDS
        retire_deadline = start + RETIRE_SECONDS
        health_deadline = start + PASS_SECONDS
        # These cursors schedule work only. They never acknowledge data.
        progress_path = state_dir / "schedule.json"
        progress = read_mapping(progress_path)
        file_cursors = progress.get("files", {})
        if not isinstance(file_cursors, dict):
            file_cursors = {}
        file_cursors = {name: cursor for name, cursor in file_cursors.items() if name in logs}
        deferred = {"rotate": 0, "retire": 0, "health": 0}
        by_path = {}
        for fact in consumers.values():
            by_path.setdefault(fact["settings"]["logFile"], []).append(fact)

        # Rotate independent families first. Keep prior observations for any
        # family deferred by the budget; absence of a scan is not a new inode.
        marker = state_dir / "reopened.json"
        previous = read_mapping(marker)
        active = {name: identity for name, identity in previous.items() if name in logs}
        # A failed rotation remains a retention veto if its next attempt
        # is deferred. Missing/corrupt scheduling state defaults to no prune.
        rotation_ok = progress.get("rotation_ok", {})
        if not isinstance(rotation_ok, dict):
            rotation_ok = {}
        rotation_ok = {name: value for name, value in rotation_ok.items()
                       if name in logs and type(value) is bool}
        progress["rotation_ok"] = rotation_ok
        names = sorted(logs)
        for name in resume_after(names, progress.get("rotate")):
            if expired(rotate_deadline):
                deferred["rotate"] += 1
                continue
            log = logs[name]
            path = Path(log["path"])
            try:
                create_active(path)
                log_inventory(path)
                rotated = run_command([
                    settings["logrotate"], "--state", str(state_dir / f"rotate-{name}.state"),
                    log["rotateConfig"],
                ], deadline=rotate_deadline)
            except (OSError, ImportFailure):
                rotated = False
            rotation_ok[name] = rotated
            progress["rotate"] = name
            if not rotated:
                print(f"Managed log {name}: rotation failed; retaining files", file=sys.stderr)
            try:
                _, active[name] = family_inventory(path)
            except (OSError, ImportFailure, KeyError):
                active.pop(name, None)
                ok = False

        # Publish last-known outcomes, independently of this pass's deferrals.
        # Never-attempted families have no outcome; failures clear on success.
        for name, rotated in sorted(rotation_ok.items()):
            metrics.append(("website_log_rotation_ok", int(rotated), {"source": name}))
            ok &= rotated

        # Reserve time for one writer transition before any optional cleanup.
        # A challenged old writer requests another reopen on the next pass.
        pending = bool(logs) and (previous != active or progress.get("reopen_pending") is True)
        progress["reopen_pending"] = pending
        save(progress_path, progress | {"files": file_cursors})
        reopen_ok = not pending
        if pending:
            reopen_ok = run_command(settings["reopen"], deadline=reopen_deadline)
            if reopen_ok:
                save(marker, active)
                previous = active
            else:
                print("nginx log reopen failed; retaining files", file=sys.stderr)
                ok = False
        progress["reopen_pending"] = not reopen_ok

        # Resume retirement fairly across families and across a large family.
        # A deferred rotation is not a failure; an attempted failed rotation
        # or failed reopen cannot authorize retirement.
        for name in resume_after(names, progress.get("retire")):
            if expired(retire_deadline):
                deferred["retire"] += 1
                continue
            log = logs[name]
            family_ok, busy, partial, cursor, reported = retire_family(
                name, log, by_path.get(log["path"], []), settings, state_root,
                previous, reopen_ok and rotation_ok.get(name, False),
                file_cursors.get(name), retire_deadline, now,
            )
            ok &= family_ok
            progress["reopen_pending"] |= busy
            progress["retire"] = name
            if cursor is None:
                file_cursors.pop(name, None)
            else:
                file_cursors[name] = cursor
            deferred["retire"] += int(partial)
            metrics.extend(reported)

        # Health is a separate, reserved phase. Do not report deferred readers
        # as invalid or fresh; omit their samples and publish the deferred count.
        for unit in resume_after(sorted(consumers), progress.get("health")):
            if expired(health_deadline):
                deferred["health"] += 1
                continue
            report = health(consumers[unit], state_root, deadline=health_deadline)
            progress["health"] = unit
            if report is None:
                deferred["health"] += 1
                continue
            for key, value in report.items():
                metrics.append((f"website_analytics_import_{key}", value, {"consumer": unit}))
        save(progress_path, progress | {"files": file_cursors})
        metrics.extend(("website_log_maintenance_deferred", count, {"phase": phase})
                       for phase, count in deferred.items())
    return ok, metrics


def metric_lines(samples, maintenance_name=None):
    for name, value, labels in samples:
        if maintenance_name is not None:
            labels = {**labels, "maintenance": maintenance_name}
        fields = ",".join(f"{key}={json.dumps(label)}" for key, label in labels.items())
        yield f"{name}{{{fields}}} {value}" if fields else f"{name} {value}"


def write_metrics(path, ok, metrics, maintenance_name=None):
    fd, temporary = tempfile.mkstemp(prefix=".website-logs-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            samples = metrics + [
                ("website_log_maintenance_ok", int(ok), {}),
                ("website_log_maintenance_timestamp_seconds", int(time.time()), {}),
            ]
            for line in metric_lines(samples, maintenance_name):
                stream.write(line + "\n")
            os.fchmod(stream.fileno(), 0o644)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--state-root", type=Path, required=True)
    parser.add_argument("--metrics", type=Path, required=True)
    parser.add_argument("--maintenance-name", help="Identify this job in shared textfile metrics")
    args = parser.parse_args()
    os.umask(0o077)
    # Linux sends SIGIO if a lease is challenged. The lease is checked again
    # before unlink; no process is killed by a concurrent open.
    signal.signal(signal.SIGIO, lambda *_: None)
    try:
        ok, metrics = maintain(json.loads(args.config.read_text()), args.state, args.state_root)
    except (OSError, ImportFailure, ValueError, KeyError, TypeError):
        print("nginx log maintenance failed; inspect configured log paths and cursor state", file=sys.stderr)
        ok, metrics = False, []
    write_metrics(args.metrics, ok, metrics, args.maintenance_name)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
