"""Publish a selected inline classic script as a content-addressed asset."""

import argparse
import hashlib
import re
import stat
from html.parser import HTMLParser
from pathlib import Path


class InlineScript(HTMLParser):
    """Locate the original opening tag and body without reserializing HTML."""

    def __init__(self, html, script_id):
        super().__init__()
        self.script_id = script_id
        self.lines = [0] + [match.end() for match in re.finditer("\n", html)]
        self.body_start = self.body_end = None
        self.feed(html)
        self.close()
        if self.body_start is not None and self.body_end is None:
            raise ValueError("missing closing script tag")

    def source_offset(self):
        line, column = self.getpos()
        return self.lines[line - 1] + column

    def handle_starttag(self, tag, attrs):
        if ("id", self.script_id) not in attrs:
            return
        if self.body_start is not None or len(attrs) != len(dict(attrs)):
            raise ValueError("duplicate target id or attribute")
        attrs = dict(attrs)
        script_type = (attrs.get("type") or "").strip().lower()
        if (tag != "script" or script_type not in {"", "text/javascript", "application/javascript"}
                or {"src", "async", "defer", "integrity"}.intersection(attrs)
                or (attrs.get("language") or "").lower() not in {"", "javascript"}):
            raise ValueError("target must be an inline, synchronous classic JavaScript tag")
        self.body_start = self.source_offset() + len(self.get_starttag_text())

    def handle_endtag(self, tag):
        if tag == "script" and self.body_start is not None and self.body_end is None:
            self.body_end = self.source_offset()

    def handle_startendtag(self, tag, attrs):
        if ("id", self.script_id) in attrs:
            raise ValueError("target script must have an explicit closing tag")


def externalize(root, script_id, prefix, required):
    if not script_id or any(char.isspace() for char in script_id):
        raise ValueError("expected a nonempty HTML id without whitespace")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", prefix):
        raise ValueError("asset prefix must be a filename component starting with a letter or digit")
    if not stat.S_ISDIR(root.lstat().st_mode):
        raise ValueError(f"expected a document-root directory: {root}")

    assets = {}
    pages = {}
    for page in sorted(root.rglob("*.html")):
        info = page.lstat()
        if stat.S_ISDIR(info.st_mode):
            continue
        if not stat.S_ISREG(info.st_mode):
            raise ValueError(f"expected a regular HTML file: {page}")
        html = page.read_bytes().decode("utf-8")
        try:
            target = InlineScript(html, script_id)
        except ValueError as error:
            raise ValueError(f"{page}: #{script_id}: {error}") from error
        if target.body_start is None:
            continue
        # Composed directories can be read-only. Edit only an owned output inode.
        if info.st_nlink != 1:
            raise ValueError(f"refusing to rewrite hard-linked HTML: {page}")
        script = html[target.body_start:target.body_end].encode("utf-8")
        name = f"{prefix}-{hashlib.sha256(script).hexdigest()}.js"
        assets[name] = script
        pages[page.relative_to(root).as_posix()] = (target.body_start, target.body_end, name)

    # Compare the exact root-relative spelling. No user-supplied path is traversed.
    if required is not None and required not in pages:
        raise ValueError(f"missing #{script_id} in required page {required!r}")
    if not pages:
        raise ValueError(f"no HTML page contains #{script_id}")
    for name in assets:
        dest = root / name
        if dest.is_symlink() or dest.exists():
            raise ValueError(f"asset already exists: {dest}")

    for name, script in assets.items():
        with (root / name).open("xb") as asset:
            asset.write(script)
    for relative, (start, end, name) in pages.items():
        page = root / relative
        html = page.read_bytes().decode("utf-8")
        replacement = html[:start - 1] + f' src="/{name}">' + html[end:]
        mode = stat.S_IMODE(page.stat().st_mode)
        page.chmod(mode | stat.S_IWUSR)
        try:
            page.write_bytes(replacement.encode("utf-8"))
        finally:
            page.chmod(mode)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--id", required=True, help="HTML id of the inline script")
    parser.add_argument("--prefix", help="asset filename prefix (defaults to the script id)")
    parser.add_argument("--require-in", metavar="PAGE", help="require the id in this root-relative page")
    args = parser.parse_args()
    try:
        externalize(args.root, args.id, args.id if args.prefix is None else args.prefix, args.require_in)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")
