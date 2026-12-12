"""Checked, destination-local replacement of a set of repository text files."""

import os
import tempfile
from pathlib import Path


def read_source_text(path):
    # Text offsets and unchanged checks refer to the exact source, including
    # mixed LF/CRLF endings. UTF-8 is the repository source encoding.
    with path.open("r", encoding="utf-8", newline="") as stream:
        return stream.read()


def require_unchanged(path, original):
    if path.resolve() != path.absolute() or not path.is_file():
        raise RuntimeError(f"{path}: unsafe source file")
    if read_source_text(path) != original:
        raise RuntimeError(f"{path}: changed while updates were being resolved")


def stage_content(path, content):
    descriptor, temporary = tempfile.mkstemp(
        dir=path.parent, prefix=f".{path.name}.", suffix=".tmp"
    )
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, path.stat().st_mode & 0o777)
    except Exception:
        os.unlink(temporary)
        raise
    return Path(temporary)


def replace_text_files(originals, updates, dry_run=False):
    """Validate all inputs before writing; stage first, then replace.

    Recheck before each rename. Roll back completed replacements on failure
    without overwriting any subsequently changed file.
    """
    for path in updates:
        require_unchanged(path, originals[path])
    if dry_run:
        return len(updates)

    staged = {}
    replaced = []
    try:
        for path, content in updates.items():
            staged[path] = stage_content(path, content)
        for path in sorted(staged):
            require_unchanged(path, originals[path])
            os.replace(staged[path], path)
            replaced.append(path)
    except Exception as error:
        rollback_errors = []
        for path in reversed(replaced):
            temporary = None
            try:
                require_unchanged(path, updates[path])
                temporary = stage_content(path, originals[path])
                require_unchanged(path, updates[path])
                os.replace(temporary, path)
            except Exception as rollback_error:
                rollback_errors.append(f"{path}: {rollback_error}")
            finally:
                if temporary is not None:
                    temporary.unlink(missing_ok=True)
        if rollback_errors:
            raise RuntimeError(
                f"update failed: {error}; rollback failed: {'; '.join(rollback_errors)}"
            ) from error
        raise RuntimeError(f"update failed and was rolled back: {error}") from error
    finally:
        for temporary in staged.values():
            temporary.unlink(missing_ok=True)
    return len(updates)
