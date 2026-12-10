"""Compose immutable document roots; validate the final HTML asset boundary."""

import json
import shutil
import stat
import sys
from html.parser import HTMLParser
from pathlib import Path, PurePosixPath
from urllib.parse import unquote, urlsplit


def entry_path(value):
    if (
        not isinstance(value, str)
        or any(part in {"", ".", "..", ".git"} for part in value.split("/"))
        or "\\" in value
        or any(ord(char) < 32 or ord(char) == 127 for char in value)
    ):
        raise ValueError(f"Invalid static entry: {value!r}")
    return PurePosixPath(value)


def entry_mode(path):
    mode = path.lstat().st_mode
    if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
        raise ValueError(f"Static entry is not a regular file or directory: {path}")
    return mode


def source_entry(root, entry):
    # Never traverse a symlink, including intermediate directories.
    current = root
    for part in entry.parts[:-1]:
        current = current / part
        if not stat.S_ISDIR(entry_mode(current)):
            raise ValueError(f"Static input parent is not a directory: {current}")
    return current / entry.name


def checked_children(directory, names):
    # copytree invokes this before copying each directory's entries.
    for name in names:
        entry_path(name)
        entry_mode(Path(directory) / name)
    return []


def compose(output, inputs):
    output.mkdir()
    owned = set()
    parents = set()
    for item in inputs:
        root = Path(item["package"])
        if not stat.S_ISDIR(entry_mode(root)):
            raise ValueError(f"Static input is not a directory: {root}")
        entries = item["include"]
        if entries == "all":
            entries = sorted(path.name for path in root.iterdir())
        for value in entries:
            entry = entry_path(value)
            ancestors = set(entry.parents)
            if entry in owned or entry in parents or not owned.isdisjoint(ancestors):
                raise ValueError(f"Static route collision: {entry}")
            source = source_entry(root, entry)
            mode = entry_mode(source)
            target = output / entry
            target.parent.mkdir(parents=True, exist_ok=True)
            if stat.S_ISDIR(mode):
                shutil.copytree(source, target, ignore=checked_children)
            else:
                shutil.copyfile(source, target)
            owned.add(entry)
            parents.update(ancestors)


class AssetLinks(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag in {"script", "img", "source"} and attrs.get("src"):
            self.links.append(attrs["src"])
        if tag == "link" and attrs.get("href"):
            relations = (attrs.get("rel") or "").lower().split()
            if set(relations) & {
                "stylesheet", "modulepreload", "preload", "icon", "apple-touch-icon", "manifest"
            }:
                self.links.append(attrs["href"])


def files_under(root, relative=PurePosixPath()):
    directory = root / relative
    if not stat.S_ISDIR(entry_mode(directory)):
        raise ValueError(f"Static output is not a directory: {directory}")
    for child in directory.iterdir():
        entry = relative / entry_path(child.name)
        if stat.S_ISDIR(entry_mode(child)):
            yield from files_under(root, entry)
        else:
            yield entry


def local_asset(page, link):
    url = urlsplit(link)
    if url.scheme or url.netloc or not url.path:
        return None
    path = unquote(url.path, errors="strict")
    if "\\" in path or any(ord(char) < 32 or ord(char) == 127 for char in path):
        raise ValueError(f"Invalid local asset URL in {page}: {link!r}")
    parts = [] if path.startswith("/") else list(page.parent.parts)
    for part in path.split("/"):
        if part in {"", "."}:
            continue
        if part == "..":
            if not parts:
                raise ValueError(f"Local asset escapes document root in {page}: {link!r}")
            parts.pop()
        else:
            parts.append(part)
    # Asset references name files; dropping a final slash would change the target.
    if path.endswith("/"):
        raise ValueError(f"Local asset URL must name a file in {page}: {link!r}")
    return PurePosixPath(*parts)


def validate(output, required_pages):
    # One inventory of the final tree, including any postCompose assets.
    # Membership is lexical only after rejecting every symlink/special file.
    files = set(files_under(output))
    for value in required_pages:
        if entry_path(value) not in files:
            raise ValueError(f"Missing required page: {value}")
    for page in sorted(files):
        if page.suffix.lower() != ".html":
            continue
        parser = AssetLinks()
        parser.feed((output / page).read_text(encoding="utf-8"))
        parser.close()
        for link in parser.links:
            asset = local_asset(page, link)
            if asset is not None and asset not in files:
                raise ValueError(f"Missing asset in {page}: {link!r}")


def main():
    command, output, *args = sys.argv[1:]
    output = Path(output)
    if command == "compose":
        (manifest,) = args
        settings = json.loads(Path(manifest).read_text(encoding="utf-8"))
        compose(output, settings["inputs"])
    elif command == "validate":
        validate(output, args)
    else:
        raise ValueError(f"Unknown static composition command: {command}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from None
