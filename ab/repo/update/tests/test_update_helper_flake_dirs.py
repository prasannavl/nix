import contextlib
import importlib.util
import sys
import io
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock


SUPPORT = Path(__file__).resolve().parents[1]
SCRIPT = SUPPORT / "helper.py"
TMP_ROOT = Path(tempfile.gettempdir())
sys.path.insert(0, str(SCRIPT.parent))
SPEC = importlib.util.spec_from_file_location("update_helper_flake_dirs", SCRIPT)
HELPER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(HELPER)
POLICY_FILE = Path(__file__).with_name("policy.json").resolve()
LAYOUT = json.loads(POLICY_FILE.read_text())["childFlakes"]


class FlakeDirDiscoveryTests(unittest.TestCase):
    def setUp(self):
        TMP_ROOT.mkdir(parents=True, exist_ok=True)
        self.temp_dir = tempfile.TemporaryDirectory(
            prefix="test-flake-dirs.", dir=TMP_ROOT
        )
        self.addCleanup(self.temp_dir.cleanup)
        self.root = Path(self.temp_dir.name)

    def add_flake(self, *parts):
        directory = self.root.joinpath(*parts)
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "flake.nix").write_text("outputs = inputs: {};\n")
        (directory / "flake.lock").write_text("{}\n")
        return directory

    def init_git(self, ignore):
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        (self.root / ".gitignore").write_text(ignore)

    def test_discovers_root_first_then_sorted_locks(self):
        self.add_flake("pkgs/zulu")
        self.add_flake("pkgs/alpha/nested")
        self.add_flake("lib/tool")
        self.add_flake()  # root
        (self.root / "pkgs/empty").mkdir(parents=True)

        self.assertEqual(
            [Path("."), Path("lib/tool"), Path("pkgs/alpha/nested"), Path("pkgs/zulu")],
            [path.relative_to(self.root) for path in HELPER.discover_flake_dirs(self.root, LAYOUT)],
        )

    def test_git_ignored_directories_are_pruned(self):
        # Mirrors the repository layout: Git ignores tmp/ and worktrees/, and it
        # ignores nested flake.lock files, but a child lock's parent directory
        # stays discoverable because only directories are pruned.
        self.add_flake("tmp/design-g4/probe/vendor/sharded-slab")
        self.add_flake("worktrees/session")
        child = self.add_flake("pkgs/tools/abird-host-agent")
        self.add_flake()  # root
        self.init_git("tmp/\nworktrees/\nflake.lock\n!/flake.lock\n")

        self.assertEqual(
            [self.root, child],
            HELPER.discover_flake_dirs(self.root, LAYOUT),
        )

    def test_generated_names_are_pruned_without_git_metadata(self):
        for name in ("node_modules", "target", "dist", ".direnv", "tmp", "worktrees"):
            self.add_flake(name, "scratch")
        self.add_flake("tmp", ".git", "hooks")
        kept = self.add_flake("pkgs/kept")
        self.add_flake()  # root

        found = [path.relative_to(self.root) for path in HELPER.discover_flake_dirs(self.root, LAYOUT)]
        self.assertEqual([Path("."), Path("pkgs/kept")], found)
        self.assertIn(kept, HELPER.discover_flake_dirs(self.root, LAYOUT))

    def test_lock_without_flake_and_nested_checkout_are_not_selected(self):
        self.add_flake()
        self.init_git("")
        orphan = self.root / "orphan"
        orphan.mkdir()
        (orphan / "flake.lock").write_text("{}")
        nested = self.add_flake("nested")
        subprocess.run(["git", "init", "-q", str(nested)], check=True)
        self.assertEqual(HELPER.discover_flake_dirs(self.root, LAYOUT), [self.root])

    def test_lock_and_wrapper_discovery_share_package_boundaries(self):
        root = self.add_flake()
        package = self.add_flake("pkgs", "app")
        (package / "default.nix").write_text("{}")
        # Opaque children belong to package data, not to the maintenance tree.
        for name in ("vendor", "target", "dist", "node_modules", ".direnv"):
            self.add_flake("pkgs", "app", name, "dependency")
        # A real package may have the same name as generated package data.
        real_packages = [
            self.add_flake("pkgs", "tools", name)
            for name in ("vendor", "target", "dist", "node_modules", ".direnv")
        ]
        for directory in [package, *real_packages]:
            binder = Path(os.path.relpath(
                self.root / "lib/project.nix", directory
            ))
            (directory / "flake.nix").write_text(
                f"{{ outputs = inputs: import {binder}; }}\n"
            )
        nested = self.add_flake("pkgs", "nested")
        (nested / "flake.nix").write_text(
            "{ outputs = inputs: import ../../lib/project.nix; }\n"
        )
        subprocess.run(["git", "init", "-q", str(nested)], check=True)

        expected = sorted([package, *real_packages])
        self.assertEqual(
            HELPER.discover_wrappers(self.root, LAYOUT),
            [directory / "flake.nix" for directory in expected],
        )
        self.assertEqual(
            HELPER.discover_flake_dirs(self.root, LAYOUT), [root, *expected]
        )

    def test_configured_package_root_cannot_bypass_nested_checkout_boundary(self):
        self.add_flake()
        nested = self.add_flake("nested")
        subprocess.run(["git", "init", "-q", str(nested)], check=True)
        package = self.add_flake("nested", "packages", "app")
        (package / "flake.nix").write_text(
            "{ outputs = inputs: import ../../../lib/project.nix; }\n"
        )
        layout = {**LAYOUT, "root": "nested/packages"}
        with self.assertRaisesRegex(ValueError, "no repository-bound child wrappers"):
            HELPER.discover_wrappers(self.root, layout)
        self.assertEqual(HELPER.discover_flake_dirs(self.root, layout), [self.root])

    def test_symlink_lock_is_rejected(self):
        self.add_flake()
        child = self.add_flake("child")
        (child / "flake.lock").unlink()
        (child / "flake.lock").symlink_to(self.root / "flake.lock")
        with self.assertRaisesRegex(ValueError, "unsafe flake files"):
            HELPER.discover_flake_dirs(self.root, LAYOUT)

    def test_missing_root_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "missing repository root"):
            HELPER.discover_flake_dirs(self.root / "does-not-exist", LAYOUT)

    def test_flake_dirs_cli_separates_paths_by_newline_or_nul(self):
        self.add_flake("pkgs/alpha")
        self.add_flake()  # root
        for argv, separator in (([], "\n"), (["--null"], "\0")):
            with self.subTest(argv=argv):
                stdout = io.StringIO()
                with contextlib.redirect_stdout(stdout):
                    status = HELPER.main(["flake-dirs", "--policy", str(POLICY_FILE), "--root", str(self.root), *argv])
                self.assertEqual(status, 0)
                self.assertEqual(
                    [str(self.root), str(self.root / "pkgs/alpha")],
                    stdout.getvalue().split(separator)[:2],
                )
                self.assertTrue(stdout.getvalue().endswith(separator))

    def test_flake_dirs_dispatch_never_reports_or_syncs_refs(self):
        with mock.patch.object(
            HELPER, "discover_flake_dirs", return_value=[self.root]
        ) as discovery, \
                mock.patch.object(HELPER, "report_sources") as report, \
                mock.patch.object(HELPER, "sync_child_refs") as refs, \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(HELPER.main(["flake-dirs", "--policy", str(POLICY_FILE), "--root", str(self.root)]), 0)
        discovery.assert_called_once_with(self.root, LAYOUT)
        report.assert_not_called()
        refs.assert_not_called()

    def test_discovery_failure_reports_status_two(self):
        stderr = io.StringIO()
        with mock.patch.object(
            HELPER, "discover_flake_dirs", side_effect=ValueError("no root")
        ), contextlib.redirect_stderr(stderr):
            self.assertEqual(HELPER.main(["flake-dirs", "--policy", str(POLICY_FILE), "--root", str(self.root)]), 2)
        self.assertIn("update-helper flake-dirs: no root", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
