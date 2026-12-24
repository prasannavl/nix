#!/usr/bin/env python3
"""Read-only checks for the two Pvl Incus pilots, never an activation permit."""

import argparse
import json
import shlex
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = "repos/prasannavl/nix/actions/workflows/nixbot.yaml"
PILOTS = (("pvl-vlab", "pvl-vk"), ("pvl-vlab-1", "pvl.pvl-vk-1"))

# Read installed facts through the parent console. Do not run either launcher,
# open an agent journal for writing or follow user-supplied paths.
INSPECT = r"""
set -euo pipefail
trap 'echo "$1: inspection failed at $BASH_COMMAND" >&2' ERR
test "$(hostname -s)" = "$1"
systemctl is-system-running --quiet
s=$(readlink -e /run/current-system)
test "$(readlink -e /nix/var/nix/profiles/system)" = "$s"
test "$(readlink -e /sbin/init)" = "$s/init"
test "$(findmnt -no TARGET -T /var/lib/abird-host-agent)" = /var/lib
cd /var/lib/abird-host-agent
test "$(pwd -P)" = /var/lib/abird-host-agent
[[ ! -e /var/lib/az/agent && ! -L /var/lib/az/agent ]]
test "$(find . -xdev -printf . | wc -c)" -eq 11
for d in . holds jobs declaration-releases activation-authorizations backups \
         desired-resource-state-receipts desired-resource-state-deferrals; do
    mode=700
    case "$d" in .|holds|activation-authorizations) mode=711;; esac
    [[ -d $d && ! -L $d && $(stat -c %u:%g:%a "$d") = "0:0:$mode" ]]
done
for f in state.lock jobs/jobs.lock jobs/execution.lock; do
    [[ -f $f && ! -L $f && $(stat -c %u:%g:%a:%h:%s "$f") = 0:0:600:1:0 ]]
done
if [[ $s = "$3" ]]; then
    test "$(readlink -e /run/booted-system)" = "$s"
    test -x "$s/sw/bin/az-agent-generation-preflight"
    [[ ! -e "$s/etc/abird-host-agent" && ! -L "$s/etc/abird-host-agent" ]]
    agent=az-agent
    dir=az/agent
else
    test -x "$s/sw/bin/abird-host-agent-generation-preflight"
    [[ ! -e "$s/etc/az/agent" && ! -L "$s/etc/az/agent" ]]
    agent=abird-host-agent
    dir=abird-host-agent
fi
systemctl is-active --quiet "$agent-jobs.path"
systemctl is-active --quiet "$agent-desired-resource-states.path"
for work in jobs desired-resource-states; do
    test "$(systemctl show -p ActiveState --value "$agent-$work.service")" = inactive
done
echo "$s"
nixos-version --configuration-revision
jq -c '{backup_root,ids:[.resources[].id]}' "$s/etc/$dir/resources.json"
jq -c '{configHash,bootTag,recreateTag,project,name}' "$s/etc/incus-machines/$2.json"
nix path-info --offline --json --json-format 1 -r "$s"
"""


def run(*args, stdin=None):
    return subprocess.run(
        args, cwd=ROOT, input=stdin, text=True, check=True, stdout=subprocess.PIPE,
        timeout=180,
    ).stdout.strip()


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def check_incus(ssh, host, guest):
    volume = f"/1.0/storage-pools/default/volumes/custom/{host}?project=default"
    state = json.loads(run(*ssh, shlex.join(["incus", "query", volume])))
    require(state["used_by"] == [f"/1.0/instances/{host}"], f"{host}: check state volume ownership")

    # VK is nested locally; VK-1 lives in a delegated project on X2.
    prefix = ["incus", "exec", "--project", "default", host, "--"] if host == "pvl-vlab" else []
    endpoint = f"/1.0/instances/{guest['name']}?project={guest['project']}"
    instance = json.loads(run(*ssh, shlex.join([*prefix, "incus", "query", endpoint])))
    meta = json.loads(instance["config"]["user.nixos-meta"])
    proxy = json.loads(instance["config"].get("user.nixos-proxy-meta", "{}"))
    owner = json.loads(guest["userMeta"]["user.nixos-meta"])["controller"]
    require(instance["status"] == "Running" and instance["name"] == guest["name"]
            and meta["controller"] == owner
            and meta["bootTag"] == guest["bootTag"] and meta["recreateTag"] == guest["recreateTag"]
            and meta["configHash"] == guest["legacyConfigHash"]
            and proxy.get("configHash", meta["configHash"]) == guest["configHash"],
            f"{host}: guest stopped, changed owner or has lifecycle drift")


def check_host(ssh, rev, base, host, guest):
    print(f"{host}: checking signed system and console", flush=True)
    ref = f"git+{ROOT.as_uri()}?rev={rev}"
    system = run(
        "nix", "eval", "--offline", "--no-update-lock-file", "--no-write-lock-file",
        "--option", "allow-import-from-derivation", "false", "--raw",
        f"{ref}#nixosConfigurations.{host}.config.system.build.toplevel.outPath",
    )
    root = Path(system)
    agent = root / "etc/az/agent"
    resources = json.loads((agent / "resources.json").read_text())
    require(resources["configuration_revision"] == rev, f"{host}: wrong build revision")
    guest_spec = json.loads((root / f"etc/incus-machines/{guest}.json").read_text())
    local = json.loads(run("nix", "path-info", "--offline", "--json", "--json-format", "1", "-r", system))
    command = shlex.join(["incus", "exec", "--project", "default", host, "--",
                          "bash", "-s", "--", host, guest, system])
    output = run(*ssh, command, stdin=INSPECT)
    current, version, manifest, lifecycle, paths = output.split("\n", 4)
    installed = current == system
    require(version == (rev if installed else base), f"{host}: unexpected predecessor or mixed upgrade")
    require(json.loads(manifest) == {
        "backup_root": resources["backup_root"],
        "ids": [r["id"] for r in resources["resources"]],
    }, f"{host}: resource or backup binding changed")
    require(json.loads(lifecycle) == {k: guest_spec[k] for k in
            ("configHash", "bootTag", "recreateTag", "project", "name")},
            f"{host}: guest identity or lifecycle changed")
    check_incus(ssh, host, guest_spec)
    remote = json.loads(paths)
    common = local.keys() & remote.keys()
    require(current in remote and system in local, f"{host}: incomplete store response")
    for path in common:
        require(all(local[path][key] == remote[path][key] for key in
                    ("narHash", "narSize", "references")), f"{host}: artifact mismatch: {path}")
    delta = local.keys() - remote.keys()
    mib = sum(local[path]["narSize"] for path in delta) / 2**20
    print(f"{host}: {'booted' if installed else 'cold handoff required'}; "
          f"{len(common)} shared paths match; closure delta {len(delta)} paths ({mib:.0f} MiB)")
    return installed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="signed Pvl consumer commit directly after the installed release")
    parser.add_argument("--interface", help="local interface for the pvl-x2 SSH alias")
    args = parser.parse_args()
    rev = run("git", "rev-parse", "--verify", "--end-of-options", args.revision + "^{commit}")
    base = run("git", "rev-parse", rev + "^")
    for commit in (base, rev):
        run("git", "verify-commit", commit)
    ssh = ["ssh", "-T", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes",
           "-oUpdateHostKeys=no", "-oForwardAgent=no", "-oPermitLocalCommand=no",
           "-oClearAllForwardings=yes", "-oControlPath=none", "-oConnectTimeout=8"]
    if args.interface:
        ssh += ["-B", args.interface]
    ssh.append("pvl-x2")
    require(run(*ssh, "hostname -s") == "pvl-x2", "wrong Incus parent")
    first, second = [check_host(ssh, rev, base, *pair) for pair in PILOTS]
    require(first or not second, "out-of-order handoff: inspect Vlab before proceeding")
    api = ("gh", "api", "--hostname", "github.com")
    state = run(*api, WORKFLOW, "--jq", ".state")
    runs = run(*api, "--paginate", WORKFLOW + "/runs?per_page=100",
               "--jq", '.workflow_runs[] | select(.status!="completed") | [.run_number,.status] | @tsv')
    print(f"Nixbot: {state}; unfinished runs: {runs or 'none'}")
    require(not runs and state == "disabled_manually", "STOP: production deployment intake not paused")
    print("Observed checks passed. Verify writer exclusion, paired recovery and guest health separately.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        sys.exit(f"STOP: {exc}")
