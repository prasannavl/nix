#!/usr/bin/env python3
"""Repository update support: source reports and offline child-ref maintenance.

report-sources performs read-only external version lookups. child-refs checks or
writes wrapper URLs against root original refs; locks keep exact revisions.
flake-dirs lists repository flake directories while pruning Git-ignored trees so
scratch flakes cannot reach `nix flake update`. Common child inputs are required;
optional Crane is synchronized only when already declared. These modes never
invoke one another.
"""

import argparse
import json
import os
import re
import signal
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from source_files import read_source_text, replace_text_files


# External source reporting

VERSION_RE = re.compile(r"^v?([0-9]+(?:[._-][0-9]+)*)(.*)$")
SUPPORTED_KINDS = {
    "github-branch",
    "github-release",
    "github-tags",
    "gitlab-tags",
    "registry-tags",
}


def use_color(mode):
    if mode == "always":
        return True
    if mode == "never":
        return False
    return sys.stdout.isatty()


def styled_line(line, color, attention=False):
    if not color:
        return f"- {line}"
    color_code = "1;38;2;255;150;150" if attention else "1;38;2;232;170;117"
    return f"- \033[{color_code}m{line}\033[0m"


def request_json(url, token=None):
    headers = {"Accept": "application/json", "User-Agent": "pvl-update-report"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.load(response)


def load_sources(path):
    result = subprocess.run(
        ["nix", "eval", "--json", "--file", str(path)],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode:
        detail = result.stderr.strip() or "nix eval failed"
        raise RuntimeError(f"{path}: {detail}")
    try:
        sources = json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError(f"{path}: invalid nix eval JSON: {error}") from error
    if not isinstance(sources, dict):
        raise RuntimeError(f"{path}: sources.nix must evaluate to an attribute set")
    return sources


def load_packages(paths):
    packages = []
    for path in paths:
        for name, source in load_sources(path).items():
            if not isinstance(source, dict):
                raise RuntimeError(f"{path}: {name} must be an attribute set")
            kind = source.get("kind")
            if kind not in SUPPORTED_KINDS:
                supported = ", ".join(sorted(SUPPORTED_KINDS))
                raise RuntimeError(
                    f"{path}: {name} has unsupported report kind {kind!r}; "
                    f"expected one of: {supported}"
                )
            packages.append((name, source))
    return packages


def normalize_tag(tag, prefix=""):
    if prefix and tag.startswith(prefix):
        return tag[len(prefix) :]
    if tag.startswith("v"):
        return tag[1:]
    return tag


def version_parts(version):
    return tuple(int(part) for part in re.split(r"[._-]", version))


def latest_comparable_tag(current, tags):
    match = VERSION_RE.match(current)
    if not match:
        return current
    current_version, suffix = match.groups()
    current_parts = version_parts(current_version)
    comparable = []
    for tag in tags:
        candidate = VERSION_RE.match(tag)
        if not candidate:
            continue
        version, candidate_suffix = candidate.groups()
        if candidate_suffix != suffix:
            continue
        parts = version_parts(version)
        if len(parts) != len(current_parts):
            continue
        comparable.append((parts, tag))
    if not comparable:
        return current
    latest_parts, latest_tag = max(comparable)
    if latest_parts <= current_parts:
        return current
    return latest_tag


def is_attention_update(current, latest):
    current_match = VERSION_RE.match(current)
    latest_match = VERSION_RE.match(latest)
    if not current_match or not latest_match:
        return False
    current_parts = version_parts(current_match.group(1))
    latest_parts = version_parts(latest_match.group(1))
    if latest_parts[0] > current_parts[0]:
        return True
    return (
        current_parts[0] == 0
        and latest_parts[0] == 0
        and not current_match.group(2)
        and not latest_match.group(2)
        and len(current_parts) > 2
        and len(latest_parts) > 2
        and latest_parts[1] > current_parts[1]
    )


def github_tags(source):
    data = request_json(
        f"https://api.github.com/repos/{source['owner']}/{source['repo']}/tags?per_page=100",
        os.environ.get("GITHUB_TOKEN"),
    )
    prefix = source.get("tagPrefix", "")
    return [normalize_tag(tag["name"], prefix) for tag in data if tag.get("name")]


def github_branch_rev(source):
    data = request_json(
        f"https://api.github.com/repos/{source['owner']}/{source['repo']}/commits/{source['ref']}",
        os.environ.get("GITHUB_TOKEN"),
    )
    return data["sha"][:12]


def github_releases(source):
    data = request_json(
        f"https://api.github.com/repos/{source['owner']}/{source['repo']}/releases?per_page=100",
        os.environ.get("GITHUB_TOKEN"),
    )
    prefix = source.get("tagPrefix", "")
    return [
        normalize_tag(release["tag_name"], prefix)
        for release in data
        if release.get("tag_name")
        and not release.get("draft", False)
        and not release.get("prerelease", False)
    ]


def gitlab_tags(source):
    project = urllib.parse.quote(source["project"], safe="")
    data = request_json(
        f"https://gitlab.com/api/v4/projects/{project}/repository/tags?per_page=100"
    )
    prefix = source.get("tagPrefix", "")
    return [normalize_tag(tag["name"], prefix) for tag in data if tag.get("name")]


def dockerhub_token(repository):
    query = urllib.parse.urlencode(
        {
            "service": "registry.docker.io",
            "scope": f"repository:{repository}:pull",
        }
    )
    return request_json(f"https://auth.docker.io/token?{query}")["token"]


def registry_tags(source):
    registry = source["registry"]
    repository = source["repository"]
    token = dockerhub_token(repository) if registry == "registry-1.docker.io" else None
    data = request_json(f"https://{registry}/v2/{repository}/tags/list", token)
    return data.get("tags") or []


def current_value(source):
    if source["kind"] == "github-branch":
        return source["rev"][:12]
    return source["version"]


def latest_value(source, current):
    kind = source["kind"]
    if kind == "github-branch":
        return github_branch_rev(source)
    if kind == "github-release":
        return latest_comparable_tag(current, github_releases(source))
    if kind == "github-tags":
        return latest_comparable_tag(current, github_tags(source))
    if kind == "gitlab-tags":
        return latest_comparable_tag(current, gitlab_tags(source))
    if kind == "registry-tags":
        return latest_comparable_tag(current, registry_tags(source))
    raise RuntimeError(f"unsupported report kind: {kind}")


def report_package(name, source, color):
    current = "unknown"
    try:
        current = current_value(source)
        if not isinstance(current, str) or not current:
            raise ValueError("expected a non-empty current version")
        latest = latest_value(source, current)
        if not isinstance(latest, str) or not latest:
            raise ValueError("expected a non-empty latest version")
    except (
        KeyError,
        ValueError,
        TypeError,
        AttributeError,
        RuntimeError,
        OSError,
        urllib.error.HTTPError,
        urllib.error.URLError,
    ) as error:
        return styled_line(f"{name}: {current} [check failed: {error}]", color, True), False
    if latest == current:
        return f"- {name}: {current} [latest]", True
    return styled_line(
        f"{name}: {current} -> {latest}",
        color,
        is_attention_update(current, latest),
    ), True


def report_sources(args):
    try:
        packages = load_packages(args.sources)
    except RuntimeError as error:
        print(error, file=sys.stderr)
        return 1

    color = use_color(args.color)
    status = 0
    with ThreadPoolExecutor(max_workers=args.jobs) as executor:
        futures = {
            executor.submit(report_package, name, source, color): name
            for name, source in packages
        }
        results = []
        for future in as_completed(futures):
            line, ok = future.result()
            results.append((futures[future], line))
            if not ok:
                status = 1
    for _, line in sorted(results):
        print(line)
    return status


# Offline child input-ref maintenance

REVISION = re.compile(r"[0-9a-f]{40}")
# A small lexical scanner, not a Nix evaluator. Comments and strings cannot
# masquerade as helper imports or input assignments. Offsets preserve formatting.
TOKEN = re.compile(
    r'(?P<comment>\#[^\n]*|/\*[\s\S]*?\*/)'
    r'|(?P<string>"(?:\\[\s\S]|[^"\\])*"|\'\'[\s\S]*?\'\')'
    r'|(?P<path>\.{1,2}/[^\s;(){}\[\],"\']+)'
    r'|(?P<identifier>[A-Za-z_][A-Za-z0-9_\'\-]*)'
    r'|(?P<symbol>[^\s])'
)


def nix_tokens(text):
    return [match for match in TOKEN.finditer(text) if match.lastgroup != "comment"]


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def read_json(path):
    return json.loads(path.read_text(), object_pairs_hook=unique_object)


def validate_policy(root, path):
    policy = read_json(path)
    roots = policy["sourceRoots"]
    source_roots = [repository_path(root, roots[name]) for name in ("external", "packages")]
    if source_roots[0] == source_roots[1] or any(
        left.is_relative_to(right) for left, right in (source_roots, source_roots[::-1])
    ):
        raise ValueError("update source roots must be distinct and non-overlapping")

    layout = policy["childFlakes"]
    repository_path(root, layout["root"])
    repository_path(root, layout["binder"])
    opaque = layout.get("opaquePackageChildren", [])
    if not isinstance(opaque, list) or any(
        not isinstance(name, str) or not name or name in (".", "..", ".git", "flake.nix")
        or "/" in name for name in opaque
    ):
        raise ValueError("opaque package children must be directory basenames")
    rules = layout["inputs"]
    if not isinstance(rules, dict) or not rules:
        raise ValueError("childFlakes.inputs must contain input rules")
    for name, rule in rules.items():
        if not isinstance(rule, dict) or not isinstance(rule.get("required", True), bool):
            raise ValueError(f"invalid child input rule: {name}")
        if "repository" in rule and not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", rule["repository"]):
            raise ValueError(f"invalid GitHub repository for {name}")
        if "refPattern" in rule:
            re.compile(rule["refPattern"])
        if "refDescription" in rule and not isinstance(rule["refDescription"], str):
            raise ValueError(f"invalid ref description for {name}")

    images = policy["images"]
    if "sharedRoot" in images:
        repository_path(root, images["sharedRoot"])
    for key in ("sameMajor", "evenMinorStable"):
        values = images.get(key, [])
        if not isinstance(values, list) or any(not isinstance(value, str) or not value for value in values):
            raise ValueError(f"images.{key} must be a list of image repository names")
    for name, release in images.get("releaseTags", {}).items():
        if not isinstance(release, dict) or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", release["repository"]):
            raise ValueError(f"invalid release source for {name}")
        if not isinstance(release.get("stripPrefix", ""), str):
            raise ValueError(f"invalid release tag prefix for {name}")
    return policy


def check_policy(args):
    try:
        validate_policy(args.root, args.policy)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, re.error) as error:
        print(f"update policy: {error}", file=sys.stderr)
        return 2
    return 0


def root_urls(root, rules):
    """Resolve root input edges and return ORIGINAL GitHub URLs, not locked revs.

    Require matching original/locked source identities and immutable locked
    revisions, and apply the caller's repository/ref rules. This is an offline
    structural check, not an upstream ref lookup.
    """
    lock = read_json(root / "flake.lock")
    try:
        nodes = lock["nodes"]
        roots = nodes[lock["root"]]["inputs"]
        urls = {}
        for name, rule in rules.items():
            node = roots[name]
            if not isinstance(node, str):
                raise ValueError(f"root input {name} must have a locked node")
            original = nodes[node]["original"]
            locked = nodes[node]["locked"]
            for source in (original, locked):
                if source.get("type") != "github":
                    raise ValueError(f"unsupported source for {name}: require github")
                for field in ("owner", "repo"):
                    if not isinstance(source.get(field), str) or not re.fullmatch(
                        r"[A-Za-z0-9_.-]+", source[field]
                    ):
                        raise ValueError(f"invalid {name} source {field}")
            if any(original[key].lower() != locked[key].lower() for key in ("owner", "repo")):
                raise ValueError(f"{name} original/locked GitHub provenance mismatch")
            if not isinstance(locked.get("rev"), str) or not REVISION.fullmatch(locked["rev"]):
                raise ValueError(f"{name} requires an exact locked revision")
            if not isinstance(locked.get("narHash"), str) or not locked["narHash"]:
                raise ValueError(f"{name} requires a locked narHash")
            ref = original.get("ref")
            rev = original.get("rev")
            expected = rule.get("repository")
            if expected is not None:
                actual = f"{original['owner']}/{original['repo']}"
                if actual.lower() != expected.lower():
                    raise ValueError(f"unexpected {name} GitHub source")
            pattern = rule.get("refPattern")
            if pattern is not None:
                if rev is not None or not isinstance(ref, str) or not re.fullmatch(pattern, ref):
                    kind = rule.get("refDescription", "matching ref")
                    raise ValueError(
                        f"{name} original must use a {kind}, not a revision/default ref"
                    )
            elif rev is not None:
                if ref is not None or not isinstance(rev, str) or not REVISION.fullmatch(rev):
                    raise ValueError(f"invalid {name} original revision/ref")
                if rev != locked["rev"]:
                    raise ValueError(f"{name} original/locked revision mismatch")
            if ref is not None and (
                not isinstance(ref, str) or not re.fullmatch(r"[A-Za-z0-9_.+/-]+", ref)
            ):
                raise ValueError(f"invalid {name} original ref")
            suffix = ref if ref is not None else rev
            urls[name] = f"github:{original['owner']}/{original['repo']}"
            if suffix is not None:
                urls[name] += f"/{suffix}"
        return urls
    except (KeyError, TypeError, AttributeError) as error:
        raise ValueError(f"malformed root input lock: {error}") from error


# Compatibility for callers of the old API; URLs now preserve original refs.
locked_urls = root_urls


def repository_path(root, relative):
    path = Path(relative)
    if not path.parts or path.is_absolute() or ".." in path.parts or path.as_posix() != relative:
        raise ValueError(f"expected a repository-relative path: {relative}")
    candidate = root.resolve() / path
    if candidate.resolve() != candidate:
        raise ValueError(f"unsafe repository path: {relative}")
    return candidate


def uses_repository_helper(path, root, binder):
    """Recognize the canonical repository package-composition binder.

    Child wrappers are repository-bound only when executable Nix code references
    the selected binder. Comments, strings, similarly named helpers, and
    unrelated repository paths do not count.
    """
    binder = repository_path(root, binder)
    for token in nix_tokens(read_source_text(path)):
        if token.lastgroup == "path":
            imported = Path(os.path.abspath(path.parent / token.group()))
            if imported == binder:
                return True
    return False


# Outside the package tree, generated directories are always scratch.
# Inside it, generated and configured opaque children are excluded at source
# boundaries, not by package/group name.
PACKAGE_GENERATED_CHILDREN = frozenset(("node_modules", "target", "dist", ".direnv"))
PACKAGE_MARKERS = frozenset(("default.nix", "Cargo.toml", "package.json"))
SCRATCH_DIRS = frozenset((".git", "tmp", "worktrees"))


def walk_repository(root, layout, *, packages_only=False):
    """Walk owned source trees without following aliases or nested checkouts.

    Wrapper discovery restricts descent to the package tree, but still
    passes through its ancestors so it cannot bypass a traversal boundary.
    """
    packages = repository_path(root, layout["root"])
    git_ignored = git_ignored_paths(root)
    opaque = frozenset(layout.get("opaquePackageChildren", ()))

    def walk_error(error):
        raise error

    for directory, dirs, files in os.walk(root, followlinks=False, onerror=walk_error):
        parent = Path(directory)
        if parent != root and (".git" in dirs or ".git" in files):
            dirs[:] = []
            continue

        in_packages = parent.is_relative_to(packages)
        ignored = SCRATCH_DIRS
        if not in_packages:
            ignored = ignored | PACKAGE_GENERATED_CHILDREN
        elif PACKAGE_MARKERS.intersection(files):
            ignored = ignored | PACKAGE_GENERATED_CHILDREN | opaque

        # Exclude both generated directories and dangling generated links before
        # checking aliases. Keep real packages with ordinary generated names.
        dirs[:] = sorted(
            name for name in dirs
            if name not in ignored and parent / name not in git_ignored
        )
        files = [name for name in files if name not in ignored]
        if packages_only and not in_packages:
            dirs[:] = [name for name in dirs if packages.is_relative_to(parent / name)]
            continue
        if in_packages:
            for name in dirs + files:
                entry = parent / name
                if entry.is_symlink() and (
                    name in dirs or name == "flake.nix" or not entry.is_file()
                ):
                    raise ValueError(f"unsafe symlink path: {entry.relative_to(root)}")
        yield parent, dirs, files


def discover_wrappers(root, layout):
    """Discover repository-bound child wrappers without a second inventory."""
    root = root.resolve()
    packages = repository_path(root, layout["root"])
    if not packages.is_dir():
        raise ValueError(f"missing or unsafe child package directory: {layout['root']}")

    discovered = []
    for parent, dirs, files in walk_repository(root, layout, packages_only=True):
        if "flake.nix" not in files and "flake.nix" not in dirs:
            continue
        path = parent / "flake.nix"
        relative = path.relative_to(root)
        if (
            path.is_symlink()
            or not path.is_file()
            or not path.resolve().is_relative_to(packages)
        ):
            raise ValueError(f"missing or unsafe child wrapper: {relative}")
        if uses_repository_helper(path, root, layout["binder"]):
            if path.parent == packages:
                raise ValueError(f"invalid child wrapper path: {relative}")
            discovered.append(path)
    if not discovered:
        raise ValueError(f"no repository-bound child wrappers discovered under {layout['root']}")
    return sorted(discovered)


def git_ignored_paths(root):
    """Return absolute Git-ignored paths under root, or an empty set without Git.

    Discovery must match what Nix can see: paths hidden from Git are invisible to
    `nix flake update`. Only directories are pruned from the walk, so an ignored
    child flake.lock (Git ignores nested locks) stays updateable while its parent
    directory is not itself ignored. The command is read-only and offline.
    """
    if not (root / ".git").exists():
        return frozenset()
    result = subprocess.run(
        [
            "git", "-C", str(root), "ls-files", "--others", "--ignored",
            "--exclude-standard", "--directory", "-z",
        ],
        check=False,
        capture_output=True,
    )
    if result.returncode:
        detail = os.fsdecode(result.stderr).strip() or "git ls-files failed"
        raise ValueError(f"cannot discover ignored paths: {detail}")
    return frozenset(
        root / os.fsdecode(entry)
        for entry in result.stdout.split(b"\0")
        if entry
    )


def discover_flake_dirs(root, layout):
    """Return owned flake directories with locks, root first.

    Use the same package and Git boundaries as child-wrapper discovery.
    Independent local flakes may still have locks; an orphan lock is never
    a flake target.
    """
    root = root.resolve()
    if not root.is_dir():
        raise ValueError(f"missing repository root: {root}")
    discovered = []
    for parent, dirs, files in walk_repository(root, layout):
        if "flake.lock" not in files:
            continue
        flake = parent / "flake.nix"
        lock = parent / "flake.lock"
        if flake.is_symlink() or lock.is_symlink() or not lock.is_file():
            raise ValueError(f"unsafe flake files: {parent}")
        if not flake.is_file():
            if "flake.nix" in dirs:
                raise ValueError(f"unsafe flake files: {parent}")
            continue
        discovered.append(parent)
    return sorted(discovered)


def list_flake_dirs(args):
    try:
        layout = validate_policy(args.root, args.policy)["childFlakes"]
        directories = discover_flake_dirs(args.root, layout)
    except (ValueError, OSError, KeyError, TypeError, AttributeError, re.error) as error:
        print(f"update-helper flake-dirs: {error}", file=sys.stderr)
        return 2
    separator = "\0" if args.null else "\n"
    if directories:
        sys.stdout.write(separator.join(map(str, directories)) + separator)
    return 0


def input_statements(tokens):
    """Split the one conventional inputs block at non-nested semicolons.

    This only balances lexical delimiters; it does not interpret Nix expressions.
    Unsupported declarations are rejected by update_wrapper, not normalized.
    """
    anchors = [
        index + 2 for index in range(len(tokens) - 2)
        if [token.group() for token in tokens[index:index + 3]] == ["inputs", "=", "{"]
    ]
    if len(anchors) != 1:
        raise ValueError("cannot locate unique child inputs block")
    opening = anchors[0]
    statements, statement, closing = [], [], []
    delimiters = {"{": "}", "(": ")", "[": "]"}
    for index in range(opening + 1, len(tokens)):
        token = tokens[index]
        value = token.group()
        if value == "}" and not closing:
            if statement:
                raise ValueError("unterminated child input declaration")
            if index + 1 == len(tokens) or tokens[index + 1].group() != ";":
                raise ValueError("unterminated child inputs block; require closing };")
            return tokens[opening], statements
        if value in delimiters:
            closing.append(delimiters[value])
        elif value in delimiters.values():
            if not closing or closing.pop() != value:
                raise ValueError("unbalanced child inputs block")
        statement.append(token)
        if value == ";" and not closing:
            statements.append(statement)
            statement = []
    raise ValueError("unterminated child inputs block")


def update_wrapper(text, urls, rules):
    _, statements = input_statements(nix_tokens(text))
    assignments = {name: [] for name in urls}
    # Reject unsupported forms BEFORE deciding an input is absent. In particular,
    # grouped/quoted/inherited Crane must not be treated as an absent input.
    for statement in statements:
        first = statement[0]
        name = first.group()
        if name == "inherit" or first.lastgroup == "string" or name == "$":
            raise ValueError("unsupported quoted/dynamic/inherited input declaration")
        if name not in assignments:
            continue
        if [token.group() for token in statement[:4]] != [name, ".", "url", "="]:
            raise ValueError(f"unsupported {name} input declaration; require {name}.url")
        if (
            len(statement) != 6
            or statement[4].lastgroup != "string"
            or not statement[4].group().startswith('"')
            or "${" in statement[4].group()
        ):
            raise ValueError(f"{name} input must have a literal URL")
        assignments[name].append(statement[4])
    edits = []
    for name, url in urls.items():
        matches = assignments[name]
        if len(matches) > 1:
            raise ValueError(f"ambiguous {name} input")
        if matches:
            token = matches[0]
            edits.append((token.start(), token.end(), f'"{url}"'))
        elif rules[name].get("required", True):
            raise ValueError(f"missing {name} input")
    for start, end, replacement in sorted(edits, reverse=True):
        text = text[:start] + replacement + text[end:]
    return text


def sync_child_refs(args):
    try:
        layout = validate_policy(args.root, args.policy)["childFlakes"]
        rules = layout["inputs"]
        urls = root_urls(args.root, rules)
        # Validate and prepare ALL wrappers before writing any of them.
        originals = {}
        updates = {}
        wrappers = discover_wrappers(args.root, layout)
        for path in wrappers:
            text = read_source_text(path)
            updated = update_wrapper(text, urls, rules)
            if updated != text:
                originals[path] = text
                updates[path] = updated
        if args.validate:
            return 0
        if args.write:
            replace_text_files(originals, updates)
        for path in updates:
            relative = path.relative_to(args.root.resolve())
            print(f"{'updated' if args.write else 'stale'}: {relative}")
    except (RuntimeError, ValueError, OSError, KeyError, TypeError, AttributeError, re.error) as error:
        print(f"update-helper child-refs: {error}", file=sys.stderr)
        return 2
    if args.check and updates:
        print("Run child-refs with --write after changing root input refs.")
        return 1
    print(f"{len(wrappers)} child build input refs match root flake.lock original sources.")
    return 0


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)

    policy = commands.add_parser("validate-policy", help="Validate repository update policy")
    policy.add_argument("--root", type=Path, required=True)
    policy.add_argument("--policy", type=Path, required=True)

    report = commands.add_parser(
        "report-sources", help="Report external source versions (read-only)"
    )
    report.add_argument("sources", nargs="+", type=Path)
    report.add_argument("--jobs", "-j", type=int, default=16)
    report.add_argument("--ansi", action="store_true")
    report.add_argument("--color", choices=("auto", "always", "never"), default="auto")

    refs = commands.add_parser(
        "child-refs", help="Check or synchronize declared child input refs (offline)"
    )
    refs.add_argument("--root", type=Path, default=Path.cwd())
    refs.add_argument("--policy", type=Path, required=True)
    mode = refs.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--write", action="store_true")
    mode.add_argument("--validate", action="store_true", help="Validate wrappers without requiring current refs")

    flakes = commands.add_parser(
        "flake-dirs", help="List repository flake directories, excluding ignored trees"
    )
    flakes.add_argument("--root", type=Path, default=Path.cwd())
    flakes.add_argument("--policy", type=Path, required=True)
    flakes.add_argument(
        "--null", action="store_true", help="Separate paths with NUL for safe parsing"
    )

    args = parser.parse_args(argv)
    if args.command == "report-sources":
        if args.jobs < 1:
            report.error("--jobs must be a positive integer")
        if args.ansi:
            args.color = "always"
    return args


def main(argv=None):
    args = parse_args(argv)
    if args.command == "report-sources":
        # Keep the old reporter's pipeline behavior out of offline ref checks
        # and module imports used by callers/tests.
        if hasattr(signal, "SIGPIPE"):
            signal.signal(signal.SIGPIPE, signal.SIG_DFL)
        return report_sources(args)
    if args.command == "flake-dirs":
        return list_flake_dirs(args)
    if args.command == "validate-policy":
        return check_policy(args)
    return sync_child_refs(args)


if __name__ == "__main__":
    raise SystemExit(main())
