"""Offline source-policy and installer CLI regressions. Never build or write disks."""

import os
import shlex
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


REPO = Path(__file__).resolve().parents[4]
NIX_CONFIG = "experimental-features = nix-command flakes\nallow-import-from-derivation = false"
FLAKE = '{ outputs = { self, ... }: { nixosImages.installer.fixture = {}; }; }\n'


def installer_script(name):
    result = subprocess.run(
        ["nix", "eval", "--offline", "--impure", "--raw", "--expr",
         f"toString (import ./lib/inputs.nix).az.lib.system.installer.scripts.{name}"],
        cwd=REPO, env=os.environ | {"NIX_CONFIG": NIX_CONFIG},
        check=True, text=True, capture_output=True,
    )
    return result.stdout


class InstallerSourceTests(unittest.TestCase):
    def setUp(self):
        self.scratch = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.source = self.scratch / "prepared #?%"
        self.source.mkdir()
        (self.source / "flake.nix").write_text(FLAKE)
        self.env = os.environ | {"NIX_CONFIG": NIX_CONFIG}
        for name in ("INSTALLER_REPO_ROOT", "INSTALLER_PREPARED_SOURCE",
                     "INSTALLER_BUILDER_IN_NIX_SHELL", "INSTALLER_TO_DISK_IN_NIX_SHELL"):
            self.env.pop(name, None)

    def shipping_source(self):
        return subprocess.run(
            ["nix", "eval", "--offline", "--impure", "--raw", "--expr",
             'let source = builtins.getEnv "TEST_SOURCE"; '
             'adapter = import ./lib/installer.nix {ab = (import ./lib/inputs.nix).az.lib; repoSource = source;}; '
             'module = adapter.moduleFor {installerName = "fixture"; targetConfigs = {};} '
             '{inputs = {}; lib = {}; modulesPath = "/unused"; pkgs = {};}; '
             'in module.environment.etc.nixos.source'],
            cwd=REPO, env=self.env | {"TEST_SOURCE": str(self.source)},
            capture_output=True, text=True,
        )

    def test_shipping_validates_without_rewriting_source(self):
        (self.source / "src/target").mkdir(parents=True)
        (self.source / "src/target/compiler.rs").touch()
        (self.source / "data/secrets/nested").mkdir(parents=True)
        (self.source / "data/secrets/nested/secret.age").touch()
        # The validator must not traverse symlinks.
        (self.source / "link").symlink_to("missing")
        result = self.shipping_source()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, str(self.source))
        for rel in (".git", "src/.direnv", "result-test", "tmp",
                    "data/secrets/nested/synthetic.key"):
            with self.subTest(rel=rel):
                path = self.source / rel
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
                result = self.shipping_source()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"refusing to ship {rel}", result.stderr)
                path.unlink()

    def test_bootstrap_rejects_unprepared_source_before_nix(self):
        bin_dir = self.scratch / "bin"
        bin_dir.mkdir()
        log = self.scratch / "nix-args"
        stub = bin_dir / "nix"
        stub.write_text(
            '#!/usr/bin/env bash\n'
            'printf "%s\\n" "$@" >> "$NIX_CALL_LOG"\n'
            'for arg; do [[ "$arg" != shell ]] || exit 0; done\n'
            'exec "$REAL_NIX" "$@"\n'
        )
        stub.chmod(0o755)
        env = self.env | {
            "PATH": str(bin_dir) + os.pathsep + self.env["PATH"],
            "REAL_NIX": shutil.which("nix"),
            "NIX_CALL_LOG": str(log),
        }
        for script in ("builder", "installerToDisk"):
            with self.subTest(script=script):
                log.unlink(missing_ok=True)
                command = ["bash", installer_script(script), "--help"]
                result = subprocess.run(command, env=env | {
                    "INSTALLER_REPO_ROOT": str(self.source)
                }, capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Expected a Git checkout", result.stderr)
                self.assertFalse(log.exists())
                result = subprocess.run(command, env=env | {
                    "INSTALLER_PREPARED_SOURCE": str(self.source)
                }, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                args = log.read_text().splitlines()
                self.assertIn("shell", args)
                self.assertIn("--no-write-lock-file", args)
                self.assertTrue(args[args.index("--inputs-from") + 1].endswith(
                    "/prepared%20%23%3F%25"
                ))
                self.assertTrue(args[args.index("--inputs-from") + 1].startswith("path:"))

    def test_listing_does_not_write_a_missing_lock(self):
        dependency = self.scratch / "dependency"
        dependency.mkdir()
        (dependency / "flake.nix").write_text(FLAKE)
        (self.source / "flake.nix").write_text(
            '{ inputs.dep.url = "path:' + str(dependency) + '"; '
            'outputs = {...}: {nixosImages.installer.bundle.profiles = {};}; }'
        )
        result = subprocess.run(
            ["bash", installer_script("builder"), "--list"],
            env=self.env | {"INSTALLER_PREPARED_SOURCE": str(self.source),
                            "INSTALLER_BUILDER_IN_NIX_SHELL": "1"},
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.source / "flake.lock").exists())

    def test_prepared_builder_dry_runs_keep_export_unchanged(self):
        env = self.env | {"INSTALLER_PREPARED_SOURCE": str(self.source),
                          "INSTALLER_BUILDER_IN_NIX_SHELL": "1"}
        command = ["bash", installer_script("builder"), "--dry-run"]
        result = subprocess.run(command, env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--no-link", result.stderr)
        self.assertIn("--no-write-lock-file", result.stderr)
        self.assertIn("path:", result.stderr)
        self.assertIn("nixosImages.installer.bundle.all", result.stderr)
        config = self.scratch / "targets.nix"
        config.write_text('{ name = "fixture"; targets.fixture.host = "fixture"; }\n')
        result = subprocess.run(command + ["--config", str(config)],
                                env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        line = next(line for line in result.stderr.splitlines() if line.startswith("Command:"))
        args = shlex.split(line.removeprefix("Command:"))
        self.assertEqual(args[args.index("preparedSource") + 1], str(self.source))
        spec = Path(args[args.index("specFile") + 1])
        self.assertFalse(spec.is_relative_to(self.source))
        self.assertFalse(spec.parent.exists())
        self.assertEqual(sorted(p.name for p in self.source.iterdir()), ["flake.nix"])
        result = subprocess.run(command + ["--out-link", str(self.source / "result")],
                                env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("outside the prepared source", result.stderr)


if __name__ == "__main__":
    unittest.main()
