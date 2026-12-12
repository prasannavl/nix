"""Exercise native checkout acquisition and explicit prepared exports offline."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path


REPO = Path(__file__).resolve().parents[3]
FLAKE = '{ outputs = { self, ... }: { marker = "fixture"; }; }\n'


class SelfFlakeTests(unittest.TestCase):
    def setUp(self):
        cache = REPO / ".cache"
        cache.mkdir(exist_ok=True)
        self.scratch = Path(
            self.enterContext(tempfile.TemporaryDirectory(prefix="self-flake.", dir=cache))
        )

    def fixture(self, name):
        root = self.scratch / name
        root.mkdir()
        (root / "flake.nix").write_text(FLAKE)
        return root

    def evaluate(self, root, *, arg="repoRoot", check=True):
        return subprocess.run(
            [
                "nix", "--extra-experimental-features", "nix-command flakes",
                "eval", "--offline", "--impure", "--no-warn-dirty", "--raw",
                "--option", "allow-import-from-derivation", "false", "--expr",
                'let root = builtins.getEnv "TEST_SOURCE"; '
                'helper = import ./ab/repo/self-flake.nix; '
                'flake = helper ('
                + ({
                    "repoRoot": "{repoRoot = root;}",
                    "preparedSource": "{preparedSource = root;}",
                    "both": "{repoRoot = root; preparedSource = root;}",
                    "neither": "{}",
                }[arg])
                + '); in assert flake.marker == "fixture"; flake.outPath',
            ],
            cwd=REPO,
            env=os.environ | {"TEST_SOURCE": str(root)},
            text=True,
            capture_output=True,
            check=check,
        )

    def snapshot(self, root, **kwargs):
        return Path(self.evaluate(root, **kwargs).stdout)

    @staticmethod
    def git(root, *args):
        subprocess.run(
            ["git", "-C", root, "-c", "core.hooksPath=/dev/null", *args],
            check=True,
        )

    def test_primary_and_linked_worktrees_use_tracked_working_tree(self):
        root = self.fixture("primary #?% Ω")
        self.git(root, "init", "--quiet", "-b", "main")
        self.git(root, "add", "flake.nix")
        linked = self.scratch / "linked #?% Ω"
        self.git(root, "worktree", "add", "--quiet", "--orphan", "-b", "linked", linked)
        for checkout in (root, linked):
            with self.subTest(checkout=checkout):
                (checkout / "flake.nix").write_text(FLAKE)
                (checkout / ".gitignore").write_text("*.log\n")
                (checkout / "tracked.log").write_text("index")
                (checkout / "ignored.log").touch()
                (checkout / "untracked.txt").touch()
                self.git(checkout, "add", "--force", "flake.nix", ".gitignore", "tracked.log")
                (checkout / "tracked.log").write_text("working tree")
                snapshot = self.snapshot(str(checkout) + "/")
                self.assertEqual(
                    {file.name for file in snapshot.iterdir()},
                    {".gitignore", "flake.nix", "tracked.log"},
                )
                self.assertEqual((snapshot / "tracked.log").read_text(), "working tree")
                result = self.evaluate(checkout, arg="preparedSource", check=False)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("preparedSource must be a Git-less", result.stderr)

    def test_prepared_export_is_explicit_and_preserved(self):
        root = self.fixture("prepared #?% Ω")
        (root / ".gitignore").write_text("*.log\ntarget/\n")
        (root / "intended.log").write_text("exported")
        (root / "src/target").mkdir(parents=True)
        (root / "src/target/compiler.rs").write_text("// intentional source")
        result = self.evaluate(root, check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("intentionally prepared export", result.stderr)
        snapshot = self.snapshot(root, arg="preparedSource")
        expected = sorted(str(p.relative_to(root)) for p in root.rglob("*"))
        actual = sorted(str(p.relative_to(snapshot)) for p in snapshot.rglob("*"))
        self.assertEqual(actual, expected)
        self.assertEqual((snapshot / "intended.log").read_text(), "exported")
        self.assertEqual((snapshot / "src/target/compiler.rs").read_text(), "// intentional source")
        self.assertEqual(snapshot, self.snapshot(root, arg="preparedSource"))

    def test_rejects_invalid_source_arguments(self):
        for root, arg, message in (
            (self.scratch, "repoRoot", "expected flake.nix"),
            ("relative", "repoRoot", "absolute source root"),
            (self.scratch, "both", "exactly one"),
            (self.scratch, "neither", "exactly one"),
        ):
            with self.subTest(arg=arg, root=root):
                result = self.evaluate(root, arg=arg, check=False)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)


if __name__ == "__main__":
    unittest.main()
