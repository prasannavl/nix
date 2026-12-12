"""Shared updater boundaries; no network lookups or real pin updates."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


COMMON = Path(__file__).resolve().parents[1] / "lib.sh"


class CommonUpdaterTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory(
            prefix="update fixture #?% "
        )))

    def shell(self, body, *args):
        return subprocess.run(
            ["bash", "-c", 'set -Eeuo pipefail; source "$1"; shift; ' + body,
             "fixture", str(COMMON), *map(str, args)],
            capture_output=True, text=True, timeout=15,
        )

    def test_atomic_writer_preserves_original_on_failure(self):
        target = self.root / "sources.nix"
        target.write_text("old")
        result = self.shell(
            'render() { printf incomplete; false; printf unexpected; }; '
            'alejandra() { return 0; }; write_source_file "$1" render',
            target,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(target.read_text(), "old")
        self.assertEqual(sorted(p.name for p in self.root.iterdir()), ["sources.nix"])
        for renderer, formatter in ((7, 0), (0, 8), (0, 0)):
            with self.subTest(renderer=renderer, formatter=formatter):
                result = self.shell(
                    'render() { printf new; return "$2"; }; '
                    'alejandra() { return "$FORMAT_STATUS"; }; '
                    'FORMAT_STATUS="$3"; '
                    'write_source_file "$1" render unused "$2"',
                    target, renderer, formatter,
                )
                expected = renderer or formatter
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual(target.read_text(), "old" if expected else "new")
                self.assertEqual(sorted(p.name for p in self.root.iterdir()), ["sources.nix"])

    def test_fixed_output_probe_requires_one_matching_placeholder(self):
        fake = "sha256-" + "A" * 43 + "="
        actual = "sha256-NmC2hQxrmo41rR5UpPUDMAW6bMco/KBx+CcyAV6UXhg="
        def mismatch(specified):
            return f"error: hash mismatch in fixed-output derivation 'fixture.drv':\nspecified: {specified}\ngot: {actual}\n"

        for diagnostic, expected in (
            (mismatch(fake), actual),
            (f"got: {actual}\n", None),
            (mismatch(actual), None),
            (mismatch(fake) + mismatch(actual), None),
        ):
            with self.subTest(diagnostic=diagnostic):
                result = self.shell(
                    'probe() { printf "%s" "$1" >&2; return 1; }; '
                    'fixed_output_hash fixture probe "$1"',
                    diagnostic,
                )
                if expected is None:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("placeholder hash mismatch", result.stderr)
                else:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.strip(), expected)

    def test_bootstrap_checks_source_before_fetch_and_preserves_arguments(self):
        support = self.root / "ab/repo/update"
        unit = self.root / "lib/ext/example"
        support.mkdir(parents=True)
        unit.mkdir(parents=True)
        shutil.copy2(COMMON, support)
        (self.root / "flake.nix").write_text("{outputs = {...}: {};}")
        script = unit / "update.sh"
        script.write_text(
            f'#!{shutil.which("bash")}\nset -Eeuo pipefail\n'
            'source "$(dirname "$0")/../../../ab/repo/update/lib.sh"\n'
            'update_runtime_shell "$FIXTURE_ROOT" "$0" UPDATE_FIXTURE_IN_NIX_SHELL nodejs -- "$@"\n'
        )
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        log = self.root / "nix-args"
        stub = bin_dir / "nix"
        stub.write_text(
            f'#!{shutil.which("bash")}\nset -Eeuo pipefail\n'
            'printf "%s\\n" "$@" >>"$NIX_CALL_LOG"\n'
            'for arg; do [[ "$arg" != shell ]] || exit 0; done\n'
            'exec "$REAL_NIX" "$@"\n'
        )
        stub.chmod(0o755)
        env = os.environ | {
            "PATH": str(bin_dir) + os.pathsep + os.environ["PATH"],
            "REAL_NIX": shutil.which("nix"),
            "FIXTURE_ROOT": str(self.root),
            "NIX_CALL_LOG": str(log),
            "NIX_CONFIG": "experimental-features = nix-command flakes",
            "UPDATE_FIXTURE_IN_NIX_SHELL": "0",
        }
        command = ["bash", str(script), "--report", "--file", "some path.nix"]
        rejected = subprocess.run(command, env=env, capture_output=True, text=True)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn("Expected a Git checkout", rejected.stderr)
        self.assertFalse(log.exists())

        subprocess.run(["git", "-C", str(self.root), "init", "-q"], check=True)
        accepted = subprocess.run(command, env=env, capture_output=True, text=True)
        self.assertEqual(accepted.returncode, 0, accepted.stderr)
        args = log.read_text().splitlines()
        ref = args[args.index("--inputs-from") + 1]
        self.assertTrue(ref.startswith("git+file://"), ref)
        self.assertIn("%20%23%3F%25%20", ref)
        self.assertIn("--no-write-lock-file", args)
        self.assertIn("nixpkgs#nodejs", args)
        self.assertEqual(args[-3:], ["--report", "--file", "some path.nix"])


if __name__ == "__main__":
    unittest.main()
