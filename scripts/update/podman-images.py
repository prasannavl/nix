#!/usr/bin/env python3
import argparse
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path


VERSION_RE = re.compile(r"^v?([0-9]+(?:[._-][0-9]+)*)(.*)$")
TRAILING_VERSION_RE = re.compile(
    r"^(?P<prefix>.+?)(?P<marker>v?)(?P<version>[0-9]+(?:\.[0-9]+){2,})$"
)
TIMESCALE_PG_TAG_RE = re.compile(
    r"^pg([0-9]+(?:[._-][0-9]+)*)-ts([0-9]+(?:[._-][0-9]+)*)(.*)$"
)
STABLE_BUILD_TAG_RE = re.compile(r"^stable-([0-9]+)(?:-([0-9]+))?$")
HTTP_TIMEOUT_SECONDS = 20
# Some registry front-ends (for example Cloudflare in front of
# docker.stirlingpdf.com) reject urllib's default "Python-urllib" User-Agent
# with HTTP 403 before the registry can return its Bearer challenge.
HTTP_USER_AGENT = "podman-image-updater/1.0"
REGISTRY_TAG_PAGE_SIZE = 1000
RELEASE_TAG_REPOSITORIES = {
    ("ghcr.io", "immich-app/immich-machine-learning"): ("immich-app/immich", ""),
    ("ghcr.io", "immich-app/immich-server"): ("immich-app/immich", ""),
    ("docker.stirlingpdf.com", "stirlingtools/stirling-pdf"): (
        "Stirling-Tools/Stirling-PDF",
        "v",
    ),
}
EVEN_MINOR_STABLE_REPOSITORIES = {
    ("registry-1.docker.io", "library/nginx"),
    ("docker.io", "library/nginx"),
}
SAME_MAJOR_REPOSITORIES = {
    ("registry-1.docker.io", "library/postgres"),
    ("docker.io", "library/postgres"),
}
YAML_IMAGE_RE = re.compile(
    r"""^[ \t]*image:[ \t]+(?P<quote>["']?)(?P<ref>[^'"\s,;#]+)(?P=quote)"""
    r"(?:[ \t]+#.*)?[ \t]*$"
)
YAML_BLOCK_KEY_RE = re.compile(
    r"""(["']?)([A-Za-z0-9._-]+)\1:(?:[ \t]+&[\w.-]+)?(?:[ \t]+#.*)?"""
)
SHARED_SERVICES = ("", "ab/services", "")
IMAGE_DECLARATION_RE = re.compile(
    r'^\s*(?:(?:[A-Za-z0-9_.-]+\.)?image|["\']image["\'])\s*[:=]\s*'
    r'(?P<quote>["\']?)(?P<ref>[^\'"\s,;#]+)(?P=quote)'
)


@dataclass(frozen=True)
class ImageCheck:
    ref: str
    display_name: str
    current: str
    latest: str | None
    state: str
    error: str = ""


@dataclass(frozen=True)
class ImageUse:
    ref: str
    service: str = ""
    hold: str = ""


@dataclass(frozen=True)
class TextEdit:
    path: Path
    start: int
    end: int
    replacement: str


if hasattr(signal, "SIGPIPE"):
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)


def positive_integer(value):
    try:
        number = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("must be a positive integer") from error
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def parse_args(argv=None):
    parser = argparse.ArgumentParser(
        description="Report or update declared Podman Compose image pins."
    )
    parser.add_argument("--jobs", "-j", type=positive_integer, default=16)
    parser.add_argument("--report", action="store_true", help="report without writing")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="resolve and validate updates without writing",
    )
    parser.add_argument("--ansi", action="store_true")
    parser.add_argument("--color", choices=("auto", "always", "never"), default="auto")
    args = parser.parse_args(argv)
    if args.report and args.dry_run:
        parser.error("--report and --dry-run are mutually exclusive")
    if args.ansi:
        args.color = "always"
    return args


def use_color(color_mode):
    if color_mode == "always":
        return True
    if color_mode == "never":
        return False
    return sys.stdout.isatty()


def update_line(line, color):
    if color:
        return f"- \033[1;38;2;232;170;117m{line}\033[0m"
    return f"- {line}"


def attention_line(line, color):
    if color:
        return f"- \033[1;38;2;255;150;150m{line}\033[0m"
    return f"- {line}"


def title_line(line, color):
    if color:
        return f"\033[1;38;2;255;255;255m{line}\033[0m"
    return line


def boundary_prefix(line, color):
    if color:
        return f"\033[38;2;151;190;205m{line}\033[0m"
    return line


def floating_line(line, color):
    if color:
        return f"- \033[1;38;2;215;215;215m{line}\033[0m"
    return f"- {line}"


def run_nix_eval(repo_root=None):
    expr = (
        "cfgs: builtins.mapAttrs "
        "(_: cfg: { "
        "hostName = cfg.config.networking.hostName; "
        'stackName = cfg._module.specialArgs.stack.stackName or ""; '
        "repoSource = toString cfg._module.specialArgs.inputs.self.outPath; "
        "definitions = map "
        "(definition: { "
        "file = definition.file; "
        "instances = builtins.mapAttrs "
        "(_: stack: builtins.attrNames (stack.instances or {})) "
        "definition.value; "
        '}) cfg.options.services."podman-compose".definitionsWithLocations; '
        "podmanSources = builtins.mapAttrs "
        "(_: stack: builtins.mapAttrs "
        "(_: inst: let source = inst.renderedSource or inst.source; in { "
        "source = if builtins.isPath source then builtins.readFile source else source; "
        "sourcePath = if builtins.isPath inst.source then toString inst.source else null; "
        "imageUpdateHolds = inst.imageUpdateHolds or {}; "
        "}) stack.instances) "
        'cfg.config.services."podman-compose"; '
        "}) cfgs"
    )
    result = subprocess.run(
        [
            "nix",
            "--no-warn-dirty",
            "eval",
            "--json",
            "--apply",
            expr,
            ".#nixosConfigurations",
        ],
        cwd=repo_root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(
            result.stderr.strip() or "Failed to evaluate podman-compose sources"
        )
    return json.loads(result.stdout)


def compose_image_pins(text):
    """Yield literal service image refs and their editable spans in block-form Compose."""
    parents = []
    offset = 0
    for line in text.splitlines(keepends=True):
        body = line.strip()
        start = offset
        offset += len(line)
        if not body or body.startswith("#"):
            continue
        indentation = len(line) - len(line.lstrip())
        while parents and parents[-1][0] >= indentation:
            parents.pop()
        if len(parents) == 2 and parents[0][1] == "services" and parents[1][1] is not None:
            match = YAML_IMAGE_RE.fullmatch(line.rstrip("\r\n"))
            if match:
                yield match.group("ref"), start + match.start("ref"), start + match.end("ref")
        # Keep non-mapping parents too, so block scalar text and nested settings are skipped.
        key = YAML_BLOCK_KEY_RE.fullmatch(body)
        parents.append((indentation, key.group(2) if key else None))


def images_from_yaml_text(text):
    return [
        ImageUse(match.group("ref")) for line in text.splitlines()
        if (match := YAML_IMAGE_RE.fullmatch(line))
    ]


def images_from_source(source, holds=None):
    holds = holds or {}
    if source is None:
        return []
    if isinstance(source, str):
        return images_from_yaml_text(source)
    if not isinstance(source, dict):
        return []

    services = source.get("services")
    if not isinstance(services, dict):
        return []

    images = []
    for service_name, service in services.items():
        if isinstance(service, dict) and isinstance(service.get("image"), str):
            images.append(
                ImageUse(
                    service["image"],
                    service_name,
                    holds.get(service_name, ""),
                )
            )
    return images


def image_ref(image):
    return image.ref if isinstance(image, ImageUse) else image


def image_hold(image):
    return image.hold if isinstance(image, ImageUse) else ""


def reportable_image(image):
    return not image_ref(image).startswith("localhost/nix-local/")


def collect_images_by_context_and_instance(sources, shared=None):
    contexts = {}
    for host_key, host in sources.items():
        if not isinstance(host, dict):
            continue
        host_name = host.get("hostName") or host_key
        stack_name = host.get("stackName") or ""
        podman_stacks = host.get("podmanSources") or {}
        if not isinstance(podman_stacks, dict):
            continue
        for podman_stack, instances in podman_stacks.items():
            if not isinstance(instances, dict):
                continue
            context = (stack_name, host_name, podman_stack)
            context_instances = contexts.setdefault(context, {})
            for instance_name, instance in instances.items():
                if not isinstance(instance, dict):
                    continue
                manifest = repo_relative_path(instance.get("sourcePath"), host.get("repoSource"))
                if shared is not None and manifest in shared:
                    if shared[manifest]:
                        context_instances[instance_name] = shared[manifest]
                    continue
                images = set(
                    filter(
                        reportable_image,
                        images_from_source(
                            instance.get("source"),
                            instance.get("imageUpdateHolds"),
                        ),
                    )
                )
                if images:
                    context_instances[instance_name] = sorted(
                        images,
                        key=lambda image: (image.ref, image.service),
                    )
    return {
        context: dict(sorted(instances.items()))
        for context, instances in contexts.items()
        if instances
    }


def repo_relative_path(path, repo_source):
    if not path or not repo_source:
        return None
    try:
        relative = Path(path).relative_to(repo_source)
    except ValueError:
        return None
    return relative if ".." not in relative.parts else None


def local_source_file(path, repo_source, repo_root, *, module=False):
    relative = repo_relative_path(path, repo_source)
    if relative is None:
        return None
    local_path = repo_root / relative
    if module and local_path.is_dir():
        local_path = local_path / "default.nix"
    if not local_path.is_file():
        return None
    resolved = local_path.resolve()
    return resolved if resolved.is_relative_to(repo_root.resolve()) else None


def collect_source_files_by_context_and_instance(sources, repo_root):
    contexts = {}
    for host_key, host in sources.items():
        if not isinstance(host, dict):
            continue
        host_name = host.get("hostName") or host_key
        stack_name = host.get("stackName") or ""
        repo_source = host.get("repoSource") or ""

        for definition in host.get("definitions") or []:
            if not isinstance(definition, dict):
                continue
            source_file = local_source_file(
                definition.get("file"), repo_source, repo_root, module=True
            )
            if source_file is None:
                continue
            for podman_stack, instance_names in (
                definition.get("instances") or {}
            ).items():
                context = (stack_name, host_name, podman_stack)
                context_instances = contexts.setdefault(context, {})
                for instance_name in instance_names:
                    context_instances.setdefault(instance_name, set()).add(source_file)

        for podman_stack, instances in (host.get("podmanSources") or {}).items():
            if not isinstance(instances, dict):
                continue
            context = (stack_name, host_name, podman_stack)
            context_instances = contexts.setdefault(context, {})
            for instance_name, instance in instances.items():
                if not isinstance(instance, dict):
                    continue
                source_file = local_source_file(
                    instance.get("sourcePath"), repo_source, repo_root
                )
                if source_file is not None:
                    context_instances[instance_name] = {source_file}

    return {
        context: {
            instance_name: sorted(source_files)
            for instance_name, source_files in sorted(instances.items())
        }
        for context, instances in contexts.items()
        if instances
    }


def build_inventory(sources, repo_root):
    owners = collect_source_files_by_context_and_instance(sources, repo_root)
    tracked = subprocess.run(
        ["git", "-C", str(repo_root), "ls-files", "-z", "--", ":(glob)ab/services/**/compose.yaml"],
        check=True, stdout=subprocess.PIPE,
    ).stdout
    shared = {}
    for name in os.fsdecode(tracked).split("\0"):
        relative = Path(name)
        if not name or {"examples", "fixtures", "tests"}.intersection(relative.parts):
            continue
        manifest = repo_root / relative
        if not manifest.is_file() or manifest.resolve() != manifest:
            continue
        refs = {
            ref for ref, _, _ in compose_image_pins(manifest.read_text()) if reportable_image(ref)
        }
        shared[relative] = [ImageUse(ref) for ref in sorted(refs)]

    contexts = collect_images_by_context_and_instance(sources, shared)
    for relative, images in shared.items():
        if images:
            name = relative.as_posix()
            contexts.setdefault(SHARED_SERVICES, {})[name] = images
            owners.setdefault(SHARED_SERVICES, {})[name] = [repo_root / relative]
    return contexts, owners


def parse_image_ref(ref):
    image = ref
    digest = None
    if "@" in image:
        image, digest = image.rsplit("@", 1)

    slash = image.rfind("/")
    colon = find_tag_separator(image)
    if colon > slash:
        name = image[:colon]
        tag = image[colon + 1 :]
    else:
        name = image
        tag = "latest"

    parts = name.split("/", 1)
    if len(parts) == 1 or (
        "." not in parts[0] and ":" not in parts[0] and parts[0] != "localhost"
    ):
        registry = "registry-1.docker.io"
        repository = f"library/{name}" if len(parts) == 1 else name
    else:
        registry = parts[0]
        repository = parts[1]
        if registry in {"docker.io", "registry-1.docker.io"} and "/" not in repository:
            repository = f"library/{repository}"

    display_name = name
    return registry, repository, display_name, tag, digest


def find_tag_separator(image):
    separator = -1
    parameter_depth = 0
    idx = 0
    while idx < len(image):
        if image.startswith("${", idx):
            parameter_depth += 1
            idx += 2
            continue
        char = image[idx]
        if char == "}" and parameter_depth > 0:
            parameter_depth -= 1
        elif char == ":" and parameter_depth == 0:
            separator = idx
        idx += 1
    return separator


class HttpRequestFailure(RuntimeError):
    def __init__(self, url, detail):
        self.detail = detail
        endpoint = urllib.parse.urlsplit(url)
        endpoint = endpoint._replace(
            netloc=endpoint.netloc.rsplit("@", 1)[-1], query="", fragment=""
        )
        super().__init__(f"GET {urllib.parse.urlunsplit(endpoint)}: {detail}")


def request_json(url, token=None):
    headers = {
        "Accept": "application/json",
        "User-Agent": HTTP_USER_AGENT,
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    phase = "opening the request"
    try:
        with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT_SECONDS) as response:
            phase = "reading the response body"
            return json.load(response)
    except urllib.error.HTTPError:
        raise
    except (urllib.error.URLError, OSError, json.JSONDecodeError) as error:
        reason = error.reason if isinstance(error, urllib.error.URLError) else error
        if isinstance(reason, TimeoutError):
            detail = (
                f"timed out while {phase} "
                f"(socket timeout: {HTTP_TIMEOUT_SECONDS}s)"
            )
        elif isinstance(reason, json.JSONDecodeError):
            detail = f"invalid JSON while {phase}: {reason.msg}"
        else:
            detail = f"failed while {phase}: {reason}"
        raise HttpRequestFailure(url, detail) from error


def request_failure(stage, url, error):
    detail = error.detail if isinstance(error, HttpRequestFailure) else str(error)
    return HttpRequestFailure(url, f"{stage}: {detail}")


def bearer_parameters(challenge):
    parameters = []
    found = False
    for item in urllib.request.parse_http_list(challenge):
        scheme = re.match(r"^([A-Za-z][A-Za-z0-9_-]*)\s+(?!\s*=)(.*)$", item)
        if scheme:
            if found:
                break
            if scheme[1].lower() == "bearer":
                found = True
                parameters.append(scheme[2])
        elif found:
            parameters.append(item)
    if not found:
        return None
    normalized = []
    for parameter in parameters:
        key, separator, value = parameter.partition("=")
        if not separator or not key.strip() or not value.strip():
            raise RuntimeError("Malformed registry Bearer challenge parameter")
        normalized.append(f"{key.strip()}={value.strip()}")
    parameters = urllib.request.parse_keqv_list(normalized)
    return {key.lower(): value for key, value in parameters.items()}


def registry_token_url(parameters):
    realm = parameters.get("realm")
    if not realm:
        raise RuntimeError("Registry Bearer challenge has no token realm")
    endpoint = urllib.parse.urlsplit(realm)
    if endpoint.scheme != "https" or not endpoint.netloc or endpoint.username is not None:
        raise RuntimeError("Registry Bearer token realm must be an absolute HTTPS URL")
    query = urllib.parse.parse_qsl(endpoint.query, keep_blank_values=True)
    if "service" in parameters:
        query.append(("service", parameters["service"]))
    for scope in parameters.get("scope", "").split():
        query.append(("scope", scope))
    return urllib.parse.urlunsplit(
        endpoint._replace(query=urllib.parse.urlencode(query))
    )


def request_registry_json_with_token(url, token=None):
    if token is not None:
        try:
            return request_json(url, token), token
        except (urllib.error.URLError, RuntimeError) as error:
            raise request_failure(
                "Authenticated registry tag lookup failed", url, error
            ) from error

    try:
        return request_json(url), None
    except urllib.error.HTTPError as error:
        if error.code != 401:
            raise request_failure("Registry tag lookup failed", url, error) from error
        if hasattr(error.headers, "get_all"):
            challenges = error.headers.get_all("WWW-Authenticate", [])
        else:
            challenges = [error.headers.get("WWW-Authenticate", "")]
        parameters = None
        for challenge in challenges:
            parameters = bearer_parameters(challenge)
            if parameters is not None:
                break
        if parameters is None:
            raise request_failure(
                "Registry tag lookup failed", url,
                f"{error}; no supported Bearer authentication challenge",
            ) from error
    except (urllib.error.URLError, RuntimeError) as error:
        raise request_failure("Registry tag lookup failed", url, error) from error

    token_url = registry_token_url(parameters)
    try:
        data = request_json(token_url)
    except (urllib.error.URLError, RuntimeError) as error:
        raise request_failure("Registry token request failed", token_url, error) from error
    token = data.get("token") or data.get("access_token")
    if not isinstance(token, str) or not token:
        raise request_failure(
            "Registry token request failed", token_url,
            "Registry token endpoint returned no Bearer token",
        )
    try:
        return request_json(url, token), token
    except (urllib.error.URLError, RuntimeError) as error:
        raise request_failure("Authenticated registry tag lookup failed", url, error) from error


def request_registry_json(url):
    data, _ = request_registry_json_with_token(url)
    return data


def quay_tags(repository, all_pages=False):
    namespace, _, repo = repository.partition("/")
    if not namespace or not repo:
        return []
    tags = []
    page = 1
    while True:
        parameters = {
            "limit": 100,
            "page": page,
            "onlyActiveTags": "true",
        }
        url = (
            f"https://quay.io/api/v1/repository/{namespace}/{repo}/tag/"
            f"?{urllib.parse.urlencode(parameters)}"
        )
        data = request_json(url)
        tags.extend(tag["name"] for tag in data.get("tags", []) if tag.get("name"))
        if not all_pages or not data.get("has_additional"):
            break
        next_page = data.get("page", page) + 1
        if next_page <= page:
            raise RuntimeError(f"quay.io/{repository}: tag pagination did not advance")
        page = next_page
    return list(dict.fromkeys(tags))


def latest_release_tag(registry, repository):
    release_source = RELEASE_TAG_REPOSITORIES.get((registry, repository))
    if release_source is None:
        return None
    source_repository, strip_prefix = release_source
    data = request_json(
        f"https://api.github.com/repos/{source_repository}/releases/latest",
        os.environ.get("GITHUB_TOKEN"),
    )
    tag = data.get("tag_name")
    if isinstance(tag, str) and tag:
        if strip_prefix and tag.startswith(strip_prefix):
            return tag[len(strip_prefix) :]
        return tag
    return None


def registry_tags(registry, repository, all_pages=False):
    if registry == "localhost":
        return []
    if registry == "quay.io":
        return quay_tags(repository, all_pages)
    if registry == "docker.io":
        registry = "registry-1.docker.io"
    endpoint = f"https://{registry}/v2/{repository}/tags/list"
    if not all_pages:
        data = request_registry_json(endpoint)
        return data.get("tags") or []

    tags = []
    token = None
    seen_cursors = set()
    last = None
    while True:
        parameters = {"n": REGISTRY_TAG_PAGE_SIZE}
        if last is not None:
            parameters["last"] = last
        url = f"{endpoint}?{urllib.parse.urlencode(parameters)}"
        data, token = request_registry_json_with_token(url, token)
        page = data.get("tags") or []
        if not page:
            break
        next_cursor = page[-1]
        if next_cursor in seen_cursors:
            raise RuntimeError(
                f"{registry}/{repository}: registry tag pagination did not advance"
            )
        tags.extend(page)
        seen_cursors.add(next_cursor)
        last = next_cursor
    return list(dict.fromkeys(tags))


def version_parts(version):
    return tuple(int(part) for part in re.split(r"[._-]", version))


def trailing_version_tag_parts(tag):
    leading_match = VERSION_RE.match(tag)
    if leading_match and not leading_match.group(2):
        return None
    match = TRAILING_VERSION_RE.match(tag)
    if not match:
        return None
    return match.group("prefix"), match.group("marker"), version_parts(
        match.group("version")
    )


def latest_trailing_version_tag(current, tags):
    current_parts = trailing_version_tag_parts(current)
    if current_parts is None:
        return None

    current_prefix, current_marker, current_version = current_parts
    comparable = []
    for tag in tags:
        candidate_parts = trailing_version_tag_parts(tag)
        if candidate_parts is None:
            continue
        prefix, marker, version = candidate_parts
        if prefix != current_prefix or marker != current_marker:
            continue
        if len(version) != len(current_version):
            continue
        comparable.append((version, tag))

    if not comparable:
        return current
    latest_version, latest_tag = max(comparable)
    if latest_version <= current_version:
        return current
    return latest_tag


def timescale_pg_tag_parts(tag):
    match = TIMESCALE_PG_TAG_RE.match(tag)
    if not match:
        return None
    pg_version, timescale_version, suffix = match.groups()
    pg_parts = version_parts(pg_version)
    timescale_parts = version_parts(timescale_version)
    return pg_parts, timescale_parts, suffix


def latest_timescale_pg_tag(current, tags):
    current_parts = timescale_pg_tag_parts(current)
    if current_parts is None:
        return None

    current_pg_parts, current_timescale_parts, current_suffix = current_parts
    comparable = []
    for tag in tags:
        candidate_parts = timescale_pg_tag_parts(tag)
        if candidate_parts is None:
            continue
        pg_parts, timescale_parts, suffix = candidate_parts
        if suffix != current_suffix:
            continue
        if not pg_parts or pg_parts[0] != current_pg_parts[0]:
            continue
        if len(pg_parts) != len(current_pg_parts):
            continue
        if len(timescale_parts) != len(current_timescale_parts):
            continue
        comparable.append(((pg_parts, timescale_parts), tag))

    if not comparable:
        return current
    latest_parts, latest_tag = max(comparable)
    if latest_parts <= (current_pg_parts, current_timescale_parts):
        return current
    return latest_tag


def stable_build_tag_parts(tag):
    match = STABLE_BUILD_TAG_RE.match(tag)
    if not match:
        return None
    build, revision = match.groups()
    return int(build), int(revision or 0)


def latest_stable_build_tag(current, tags):
    current_parts = stable_build_tag_parts(current)
    if current_parts is None:
        return None

    comparable = [
        (parts, tag)
        for tag in tags
        if (parts := stable_build_tag_parts(tag)) is not None
    ]
    if not comparable:
        return current
    latest_parts, latest_tag = max(comparable)
    if latest_parts <= current_parts:
        return current
    return latest_tag


def latest_comparable_tag(current, tags):
    timescale_latest = latest_timescale_pg_tag(current, tags)
    if timescale_latest is not None:
        return timescale_latest

    stable_build_latest = latest_stable_build_tag(current, tags)
    if stable_build_latest is not None:
        return stable_build_latest

    trailing_version_latest = latest_trailing_version_tag(current, tags)
    if trailing_version_latest is not None:
        return trailing_version_latest

    match = VERSION_RE.match(current)
    if not match:
        return None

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


def repository_tags_for_policy(registry, repository, current, tags):
    repository_key = (registry, repository)
    filtered_tags = tags

    if repository_key in EVEN_MINOR_STABLE_REPOSITORIES:
        filtered_tags = []
        for tag in tags:
            match = VERSION_RE.match(tag)
            if not match or match.group(2):
                continue
            parts = version_parts(match.group(1))
            if len(parts) >= 2 and parts[1] % 2 == 0:
                filtered_tags.append(tag)

    if repository_key in SAME_MAJOR_REPOSITORIES:
        current_match = VERSION_RE.match(current)
        if current_match:
            current_major = version_parts(current_match.group(1))[0]
            filtered_tags = [
                tag
                for tag in filtered_tags
                if (match := VERSION_RE.match(tag))
                and version_parts(match.group(1))[0] == current_major
            ]

    return filtered_tags


def is_variable_tag(tag):
    return "$" in tag


def is_floating_tag(tag):
    return tag in {"latest", "main", "alpine", "release", "rocm", "stable"} or re.match(
        r"^pg[0-9]+$", tag
    )


def comparable_tag_version(tag):
    match = VERSION_RE.match(tag)
    if match:
        return version_parts(match.group(1)), not match.group(2)
    trailing_parts = trailing_version_tag_parts(tag)
    if trailing_parts is None:
        return None
    return trailing_parts[2], True


def is_attention_update(current, latest):
    current_version = comparable_tag_version(current)
    latest_version = comparable_tag_version(latest)
    if current_version is None or latest_version is None:
        return False
    current_parts, current_is_plain = current_version
    latest_parts, latest_is_plain = latest_version
    if not current_parts or not latest_parts:
        return False
    if latest_parts[0] > current_parts[0]:
        return True
    if (
        current_parts[0] == 0
        and latest_parts[0] == 0
        and current_is_plain
        and latest_is_plain
        and len(current_parts) > 1
        and len(latest_parts) > 1
        and len(current_parts) > 2
        and len(latest_parts) > 2
        and latest_parts[1] > current_parts[1]
    ):
        return True
    return False


def latest_known_tag(registry, repository, tag, tags=None):
    release_tag = latest_release_tag(registry, repository)
    if release_tag is not None:
        if tags is None:
            tags = registry_tags(
                registry,
                repository,
                all_pages=trailing_version_tag_parts(tag) is not None,
            )
        tags = repository_tags_for_policy(
            registry,
            repository,
            tag,
            tags,
        )
        # A GitHub release can precede its published container image. Only
        # trust the release tag when the registry actually carries it, and
        # otherwise fall back to the registry's published tags.
        if release_tag in tags:
            return latest_comparable_tag(tag, [release_tag])
        return latest_comparable_tag(tag, tags)
    if tags is None:
        tags = registry_tags(
            registry,
            repository,
            all_pages=trailing_version_tag_parts(tag) is not None,
        )
    tags = repository_tags_for_policy(
        registry,
        repository,
        tag,
        tags,
    )
    return latest_comparable_tag(tag, tags)


def inspect_image(ref, tags=None):
    registry, repository, display_name, tag, digest = parse_image_ref(ref)
    if digest is not None:
        return ImageCheck(ref, display_name, tag, None, "digest")

    if is_variable_tag(tag):
        return ImageCheck(ref, display_name, tag, None, "variable")
    if is_floating_tag(tag):
        return ImageCheck(ref, display_name, tag, None, "floating")
    try:
        if isinstance(tags, Exception):
            raise tags
        latest = latest_known_tag(registry, repository, tag, tags)
    except Exception as error:
        return ImageCheck(ref, display_name, tag, None, "failed", str(error))

    if latest is None:
        return ImageCheck(ref, display_name, tag, None, "uncomparable")
    if latest == tag:
        return ImageCheck(ref, display_name, tag, latest, "latest")
    return ImageCheck(ref, display_name, tag, latest, "update")


def format_image_check(check, color):
    if check.state == "digest":
        _, _, _, _, digest = parse_image_ref(check.ref)
        return f"- {check.display_name}: {check.current}@{digest} [digest pinned]"
    if check.state == "variable":
        return floating_line(
            f"{check.display_name}: {check.current} [variable tag]", color
        )
    if check.state == "floating":
        return floating_line(
            f"{check.display_name}: {check.current} [floating tag]", color
        )
    if check.state == "failed":
        return attention_line(
            f"{check.display_name}: {check.current} [check failed: {check.error}]",
            color,
        )
    if check.state == "uncomparable":
        return f"- {check.display_name}: {check.current} [no comparable tags]"
    if check.state == "latest":
        return f"- {check.display_name}: {check.current} [latest]"

    line = f"{check.display_name}: {check.current} -> {check.latest}"
    if is_attention_update(check.current, check.latest):
        return attention_line(line, color)
    return update_line(line, color)


def image_report_line(ref, color):
    return format_image_check(inspect_image(ref), color)


def prefix_image_report_line(line, instance_name, color):
    if not line.startswith("- "):
        return line
    return f"- {boundary_prefix(instance_name, color)} | {line[2:]}"


def image_context_key(context):
    stack_name, host_name, podman_stack = context
    has_stack = bool(stack_name)
    return (has_stack, stack_name, host_name, podman_stack)


def format_context(context):
    if context == SHARED_SERVICES:
        return "Shared services (ab/services)"
    stack_name, host_name, podman_stack = context
    if not stack_name:
        return ""
    return f"{stack_name} | {host_name} | {podman_stack}"


def inspect_images(contexts, jobs):
    refs = sorted(
        {
            image_ref(image)
            for instances in contexts.values()
            for images in instances.values()
            for image in images
        }
    )
    lookups = {}
    repositories = {}
    for ref in refs:
        registry, repository, _, tag, digest = parse_image_ref(ref)
        if (
            digest is None
            and not is_variable_tag(tag)
            and not is_floating_tag(tag)
            and (registry, repository) not in RELEASE_TAG_REPOSITORIES
        ):
            key = (registry, repository)
            lookups[ref] = key
            repositories[key] = repositories.get(key, False) or (
                trailing_version_tag_parts(tag) is not None
            )

    def load_tags(key):
        registry, repository = key
        try:
            return registry_tags(registry, repository, repositories[key])
        except Exception as error:
            return error

    keys = sorted(repositories)
    with ThreadPoolExecutor(max_workers=jobs) as executor:
        tag_sets = dict(zip(keys, executor.map(load_tags, keys), strict=True))
        checks = executor.map(
            lambda ref: inspect_image(
                ref,
                tag_sets[lookups[ref]] if ref in lookups else None,
            ),
            refs,
        )
    return dict(zip(refs, checks, strict=True))


def print_inventory(contexts, checks, color):
    first_context = True
    for context in sorted(contexts, key=image_context_key):
        header = format_context(context)
        if not first_context:
            print("", flush=True)
        first_context = False
        if header:
            print(title_line(header, color), flush=True)
        for instance_name, images in contexts[context].items():
            for image in images:
                ref = image_ref(image)
                line = format_image_check(checks[ref], color)
                hold = image_hold(image)
                if hold:
                    line = f"{line} [held: {hold}]"
                print(
                    prefix_image_report_line(
                        line, instance_name, color
                    ),
                    flush=True,
                )


def print_failed_image_checks(contexts, failed, report):
    consequence = "report is incomplete" if report else "no image pins were written"
    lines = [
        f"\nPodman image checks failed for {len(failed)} unique image(s); {consequence}."
    ]
    for check in sorted(failed, key=lambda check: check.ref):
        lines.append(f"- {check.ref}")
        lines.append(f"  Error: {check.error}")
        uses = {
            (*context, instance)
            for context, instances in contexts.items()
            for instance, images in instances.items()
            if any(image_ref(image) == check.ref for image in images)
        }
        for use in sorted(uses):
            lines.append(f"  Used by: {' | '.join(part for part in use if part)}")
    print("\n".join(lines), file=sys.stderr)


def image_reference_spans(content, ref):
    spans = []
    offset = 0
    for line in content.splitlines(keepends=True):
        match = IMAGE_DECLARATION_RE.match(line)
        if match and match.group("ref") == ref:
            spans.append(
                (offset + match.start("ref"), offset + match.end("ref"))
            )
        offset += len(line)
    return spans


def quoted_token_spans(content, token):
    pattern = re.compile(rf'(?P<quote>["\']){re.escape(token)}(?P=quote)')
    return [(match.start() + 1, match.end() - 1) for match in pattern.finditer(content)]


def replacement_ref(check):
    registry, repository, display_name, _, digest = parse_image_ref(check.ref)
    del registry, repository
    if digest is not None or check.latest is None:
        raise ValueError(f"{check.ref}: image is not updateable")
    return f"{display_name}:{check.latest}"


def candidate_edits(check, source_files, contents, shared_manifests=()):
    if not source_files:
        raise ValueError(f"{check.ref}: no local owning source file")

    replacement = replacement_ref(check)
    exact_matches = {}
    for path in source_files:
        content = contents.setdefault(path, path.read_text())
        if path in shared_manifests:
            spans = [
                (start, end) for ref, start, end in compose_image_pins(content) if ref == check.ref
            ]
            if not spans:
                raise ValueError(f"{path}: no literal service image matching {check.ref}")
        else:
            spans = image_reference_spans(content, check.ref)
        if spans:
            exact_matches[path] = spans

    if len(exact_matches) > 1:
        paths = ", ".join(str(path) for path in sorted(exact_matches))
        raise ValueError(f"{check.ref}: declaration is ambiguous across {paths}")
    if exact_matches:
        path, spans = next(iter(exact_matches.items()))
        return [TextEdit(path, start, end, replacement) for start, end in spans]

    quoted_ref_matches = []
    for path in source_files:
        content = contents.setdefault(path, path.read_text())
        quoted_ref_matches.extend(
            (path, start, end) for start, end in quoted_token_spans(content, check.ref)
        )
    if len(quoted_ref_matches) > 1:
        raise ValueError(
            f"{check.ref}: quoted declaration is ambiguous across owning sources"
        )
    if quoted_ref_matches:
        path, start, end = quoted_ref_matches[0]
        return [TextEdit(path, start, end, replacement)]

    tag_matches = []
    for path in source_files:
        content = contents.setdefault(path, path.read_text())
        tag_matches.extend(
            (path, start, end)
            for start, end in quoted_token_spans(content, check.current)
        )
    if len(tag_matches) != 1:
        raise ValueError(
            f"{check.ref}: expected one quoted {check.current!r} pin in owning sources, "
            f"found {len(tag_matches)}"
        )
    path, start, end = tag_matches[0]
    return [TextEdit(path, start, end, check.latest)]


def plan_updates(contexts, source_files, checks):
    contents = {}
    edits = {}
    errors = []
    candidate_cache = {}
    policies = {}
    shared_manifests = {
        path for paths in source_files.get(SHARED_SERVICES, {}).values() for path in paths
    }

    for context in sorted(contexts, key=image_context_key):
        for instance_name, images in contexts[context].items():
            owning_files = tuple(
                source_files.get(context, {}).get(instance_name, [])
            )
            for image in images:
                ref = image_ref(image)
                check = checks[ref]
                if check.state != "update":
                    continue
                key = (ref, check.latest, owning_files)
                policies.setdefault(key, set()).add(bool(image_hold(image)))

    conflicting_policies = {
        key for key, values in policies.items() if values == {False, True}
    }
    for ref, latest, owning_files in sorted(conflicting_policies):
        owners = ", ".join(str(path) for path in owning_files) or "<none>"
        errors.append(
            f"{ref}: conflicting held and automatic uses for the same owning "
            f"sources ({owners}) while resolving {latest}"
        )

    for context in sorted(contexts, key=image_context_key):
        for instance_name, images in contexts[context].items():
            owning_files = source_files.get(context, {}).get(instance_name, [])
            for image in images:
                ref = image_ref(image)
                check = checks[ref]
                policy_key = (ref, check.latest, tuple(owning_files))
                if (
                    check.state != "update"
                    or image_hold(image)
                    or policy_key in conflicting_policies
                ):
                    continue
                cache_key = (ref, check.latest, tuple(owning_files))
                if cache_key not in candidate_cache:
                    try:
                        candidate_cache[cache_key] = candidate_edits(
                            check, owning_files, contents, shared_manifests
                        )
                    except (OSError, ValueError) as error:
                        candidate_cache[cache_key] = error
                result = candidate_cache[cache_key]
                if isinstance(result, Exception):
                    location = format_context(context)
                    errors.append(f"{location} | {instance_name}: {result}")
                    continue
                for edit in result:
                    key = (edit.path, edit.start, edit.end)
                    previous = edits.get(key)
                    if (
                        previous is not None
                        and previous.replacement != edit.replacement
                    ):
                        errors.append(
                            f"{edit.path}: conflicting replacements for "
                            f"{contents[edit.path][edit.start : edit.end]!r}"
                        )
                    else:
                        edits[key] = edit

    return list(edits.values()), contents, sorted(set(errors))


def updated_contents(edits, originals):
    grouped = {}
    for edit in edits:
        grouped.setdefault(edit.path, []).append(edit)

    updates = {}
    for path, path_edits in grouped.items():
        content = originals[path]
        ordered = sorted(path_edits, key=lambda item: item.start)
        for previous, current in zip(ordered, ordered[1:]):
            if current.start < previous.end:
                raise RuntimeError(f"{path}: overlapping image pin replacements")
        for edit in reversed(ordered):
            if content[edit.start : edit.end] == edit.replacement:
                continue
            content = content[: edit.start] + edit.replacement + content[edit.end :]
        updates[path] = content
    return updates


def stage_content(path, content):
    descriptor, temporary = tempfile.mkstemp(
        dir=path.parent, prefix=f".{path.name}.", suffix=".tmp"
    )
    try:
        with os.fdopen(descriptor, "w") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, path.stat().st_mode & 0o777)
    except Exception:
        os.unlink(temporary)
        raise
    return Path(temporary)


def apply_updates(edits, originals, dry_run=False):
    updates = updated_contents(edits, originals)
    for path, original in originals.items():
        if path in updates and path.read_text() != original:
            raise RuntimeError(f"{path}: changed while updates were being resolved")
    if dry_run:
        return len(updates)

    staged = {}
    try:
        for path, content in updates.items():
            staged[path] = stage_content(path, content)
    except Exception:
        for temporary in staged.values():
            temporary.unlink(missing_ok=True)
        raise

    replaced = []
    try:
        for path in sorted(staged):
            os.replace(staged[path], path)
            replaced.append(path)
    except Exception as error:
        rollback_errors = []
        for path in reversed(replaced):
            try:
                os.replace(stage_content(path, originals[path]), path)
            except Exception as rollback_error:
                rollback_errors.append(f"{path}: {rollback_error}")
        detail = "; ".join(rollback_errors)
        if detail:
            raise RuntimeError(
                f"update failed: {error}; rollback failed: {detail}"
            ) from error
        raise RuntimeError(f"update failed and was rolled back: {error}") from error
    finally:
        for temporary in staged.values():
            temporary.unlink(missing_ok=True)
    return len(updates)


def repository_root():
    result = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        check=True,
        capture_output=True,
        text=True,
    )
    return Path(result.stdout.strip())


def main():
    args = parse_args()
    color = use_color(args.color)
    try:
        repo_root = repository_root()
        sources = run_nix_eval(repo_root)
        contexts, source_files = build_inventory(sources, repo_root)
    except (OSError, RuntimeError, subprocess.CalledProcessError, UnicodeError) as error:
        print(error, file=sys.stderr)
        return 1
    checks = inspect_images(contexts, args.jobs)
    print_inventory(contexts, checks, color)

    failed = [check for check in checks.values() if check.state == "failed"]
    if failed:
        print_failed_image_checks(contexts, failed, args.report)
        return 1
    if args.report:
        return 0

    edits, originals, errors = plan_updates(contexts, source_files, checks)
    if errors:
        print("", file=sys.stderr)
        for error in errors:
            print(f"Update error: {error}", file=sys.stderr)
        return 1
    if not edits:
        print("\nNo Podman image updates.")
        return 0

    try:
        changed_files = apply_updates(edits, originals, args.dry_run)
    except (OSError, RuntimeError) as error:
        print(f"Update error: {error}", file=sys.stderr)
        return 1

    action = "Would update" if args.dry_run else "Updated"
    print(f"\n{action} {len(edits)} image pin(s) in {changed_files} file(s).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
