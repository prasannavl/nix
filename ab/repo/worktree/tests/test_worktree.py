"""Exercise installed commands with real linked checkouts; no commits or network."""

import fcntl
import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class WorktreeTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.env = {"PATH": os.environ["PATH"], "HOME": str(self.root)}
        self.tree = self.root / "linked checkout"
        self.git("init", "-q")
        self.git("worktree", "add", "--orphan", "-qb", "topic", self.tree)
        self.admin = Path(self.git("-C", self.tree, "rev-parse", "--absolute-git-dir"))
        self.cache = self.root / ".cache/build" / self.admin.name
        self.workspace(self.tree)
        self.workspace(self.root)

    def workspace(self, ws):
        (ws / "desktop").mkdir()
        (ws / "desktop/Cargo.toml").touch()
        (ws / "Cargo.toml").write_text('[workspace]\nmembers=["desktop"]\n')
        (ws / "Cargo.lock").write_text(
            '[[package]]\nname="demo"\n[[package]]\nname="lib"\nsource="registry+example"\n'
        )

    def git(self, *args):
        return subprocess.check_output(
            ["git", *args], cwd=self.root, env=self.env, text=True
        ).strip()

    def wt(self, *args, cwd=None, code=0, **env):
        result = subprocess.run(
            ["worktree", *args],
            env=self.env | env,
            cwd=cwd or self.tree,
            check=False,
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertEqual(result.returncode, code, result.stdout + result.stderr)
        return result.stdout

    def shell_target(self, cwd, **env):
        return subprocess.check_output(
            ["bash", "-eu", "-c", os.environ["WORKTREE_HOOK"] + "printenv CARGO_TARGET_DIR || echo unset"],
            cwd=cwd,
            env=self.env | env,
            text=True,
        ).strip()

    def test_automatic_placement_and_reuse(self):
        self.assertEqual(self.shell_target(self.root, CARGO_TARGET_DIR=str(self.cache)), "unset")
        self.assertFalse(self.cache.exists())
        self.assertEqual(self.shell_target(self.tree / "desktop"), str(self.cache))
        self.assertFalse((self.tree / "target").exists())
        self.assertFalse((self.admin / "worktree-build-id").exists())
        self.assertEqual(list(self.cache.iterdir()), [])
        # Existing caches need no registration, even if an older tool left metadata.
        legacy = self.cache / "worktree.json"
        legacy.write_text("unused")
        new = self.root / "renamed"
        self.git("worktree", "move", self.tree, new)
        self.assertEqual(self.shell_target(new), str(self.cache))
        self.assertEqual(legacy.read_text(), "unused")

    def test_exec_prepares_on_demand_and_preserves_the_command(self):
        self.wt("exec", "--", code=2)
        self.assertFalse(self.cache.exists())
        arg = "a b; $HOME *"
        output = self.wt(
            "exec", "--", "bash", "-c",
            'printf "%s\\n" "$PWD" "$WORKTREE_BUILD_DIR" "$CARGO_TARGET_DIR" "$@"; exit 17',
            "_", arg, "--profile", "release", cwd=self.tree / "desktop", code=17,
        )
        self.assertEqual(output.splitlines(), [
            str(self.tree / "desktop"), str(self.cache), str(self.cache), arg, "--profile", "release",
        ])
        self.assertEqual(list(self.cache.iterdir()), [])
        self.assertFalse((self.admin / "worktree-build-id").exists())
        self.assertFalse((self.tree / "target").exists())
        self.wt(
            "exec", "--", "bash", "-c",
            'test -z "${CARGO_TARGET_DIR+x}${WORKTREE_BUILD_DIR+x}${CARGO_BUILD_BUILD_DIR+x}"',
            cwd=self.root, CARGO_TARGET_DIR=str(self.cache), WORKTREE_BUILD_DIR=str(self.cache),
            CARGO_BUILD_BUILD_DIR="stale",
        )

    def test_distinct_git_ids_for_identical_basenames(self):
        other = self.root / "other" / self.tree.name
        self.git("worktree", "add", "--orphan", "-qb", "other", other)
        self.workspace(other)
        sibling = Path(self.shell_target(other, CARGO_TARGET_DIR=self.shell_target(self.tree)))
        self.assertEqual(sibling.parent, self.cache.parent)
        self.assertNotEqual(sibling, self.cache)

    def test_unsafe_outputs(self):
        self.wt("prepare", "--target", "../escape", code=2)
        for key in ("CARGO_TARGET_DIR", "CARGO_BUILD_TARGET_DIR", "CARGO_BUILD_BUILD_DIR"):
            self.wt(code=2, **{key: "shared"})
        target = self.tree / "target"
        target.symlink_to(self.root / "target")
        self.wt(code=2)
        target.unlink()
        target.mkdir()
        self.assertEqual(self.wt().strip(), str(self.cache))
        self.assertTrue(target.is_dir())
        (self.cache / "release").symlink_to(self.root)
        self.wt("exec", "--", "true", code=2)
        (self.cache / "release").unlink()
        self.cache.rmdir()
        self.cache.symlink_to(self.root)
        self.wt(code=2)

    def test_discover_locked_projects(self):
        # A member shares the parent lock; a second lock there is a conflict.
        member = self.tree / "desktop"
        (member / "Cargo.lock").write_text("package=[]")
        self.wt(code=2)
        self.assertFalse(self.cache.exists())
        (member / "Cargo.lock").unlink()

        (self.tree / ".gitignore").write_text("scratch/\n")
        for path in ("tests/fixtures/demo", "vendor/demo", "scratch/demo", "one/demo", "two/demo"):
            project = self.tree / path
            project.mkdir(parents=True)
            self.workspace(project)
        self.git("-C", self.tree, "add", "Cargo.toml", "Cargo.lock", "one", "tests", "vendor")

        # A conflict on the last project must not leave the first one linked.
        target = self.tree / "two/demo/target"
        target.mkdir()
        self.wt("prepare", code=2)
        self.assertFalse(self.cache.exists())
        self.assertFalse((self.tree / "target").is_symlink())
        target.rmdir()

        self.assertEqual(self.shell_target(member), "unset")
        self.wt("exec", "--", "printenv", "CARGO_TARGET_DIR", code=1)
        for path in ("target", "one/demo/target", "two/demo/target"):
            self.assertEqual((self.tree / path).readlink(), self.cache / "cargo" / path)
        for path in ("desktop", "tests/fixtures/demo", "vendor/demo", "scratch/demo"):
            self.assertFalse(os.path.lexists(self.tree / path / "target"))
        target.unlink()
        target.symlink_to(self.root)
        self.wt(code=2)

    def test_busy_profile_and_registry_only_seed(self):
        source = self.root / "target/debug"
        dest = self.cache / "debug"
        for folder in (".fingerprint", "build", "deps", "incremental"):
            (source / folder).mkdir(parents=True)
        for name, suffix in (("demo", "a"), ("lib", "b")):
            unit = f"{name}-{suffix * 16}"
            for folder in (".fingerprint", "build"):
                (source / folder / unit).mkdir()
            (source / "deps" / unit).touch()
        with (source / ".cargo-lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(self.wt("prepare", self.tree, cwd=self.root).strip(), str(self.cache))
        self.assertFalse(dest.exists())
        self.wt("prepare")
        if dest.exists():
            for folder in (".fingerprint", "build", "deps"):
                (entry,) = (dest / folder).iterdir()
                self.assertEqual(entry.name, "lib-" + "b" * 16)
                self.assertFalse(entry.samefile(source / folder / entry.name))
            self.assertFalse((dest / "incremental").exists())
        else:
            dest.mkdir()
        (dest / "keep").touch()
        self.wt("prepare", self.tree, cwd=self.root)
        self.wt("exec", "--", "true")
        self.assertTrue((dest / "keep").exists())


if __name__ == "__main__":
    unittest.main()
