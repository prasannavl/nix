import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[4]
CURRENT = "620.70.06"
CANDIDATE = "595.112.13"
ARTIFACTS = [
    f"NVIDIA-Linux-x86_64-{CANDIDATE}.run",
    "open-gpu-kernel-modules",
    "nvidia-settings",
    "nvidia-persistenced",
]


class NvidiaUpdateTests(unittest.TestCase):
    def setUp(self):
        scratch = REPO_ROOT / "tmp"
        scratch.mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(prefix="test-nvidia-update.", dir=scratch)
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name)
        self.unit = self.repo / "lib/ext/nvidia"
        self.unit.mkdir(parents=True)
        (self.repo / "ab/repo/update").mkdir(parents=True)
        shutil.copy2(REPO_ROOT / "ab/repo/update/lib.sh", self.repo / "ab/repo/update")
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        (self.repo / "flake.nix").write_text("{outputs = {...}: {};}")
        shutil.copy2(REPO_ROOT / "lib/ext/nvidia/update.sh", self.unit)
        self.source = self.unit / "sources.nix"
        self.initial = f'''{{
  nvidia = {{
    branch = "production";
    version = "{CURRENT}";
    sha256_64bit = "old";
    openSha256 = "old";
    settingsSha256 = "old";
    persistencedSha256 = "old";
  }};
}}
'''
        self.source.write_text(self.initial)
        self.trace = self.repo / "trace"
        self.bin = self.repo / "bin"
        self.bin.mkdir()
        self.stub("curl", '''
url="${@: -1}"
case "$url" in
*AjaxDriverService.php*)
    printf '{"IDS":[{"downloadInfo":{"DisplayVersion":"%s","IsRecommended":"1"}}]}\\n' "$CANDIDATE"
    ;;
*api.github.com/repos/NVIDIA/*/tags*)
    [[ "${TAGS:-0}" == 1 ]] || exit 22
    printf '[{"name":"620.85.02"},{"name":"595.112.07"},{"name":"580.196.11"}]\n'
    ;;
*/releases/tag/*) exit 22 ;;
*)
    [[ "$1" == -*I* && "$1" == -*L* ]] || exit 2
    printf 'head %s\\n' "$url" >>"$TRACE"
    case "$url" in
        *"${UNAVAILABLE:-never-match}"*) [[ "${STATUS:-404}" != timeout ]] || exit 28; printf '%s' "${STATUS:-404}" ;;
        *) printf '200' ;;
    esac
    ;;
esac
''')
        self.stub("nix", '''
[[ "$1 $2" == "store prefetch-file" ]] || exit 2
printf 'prefetch %s\\n' "${@: -1}" >>"$TRACE"
printf '{"hash":"sha256-test"}\\n'
''')
        self.stub("gh", "exit 1\n")
        self.stub("alejandra", "exit 0\n")

    def stub(self, name, body):
        path = self.bin / name
        path.write_text(f"#!{shutil.which('bash')}\nset -euo pipefail\n{body}")
        path.chmod(0o755)

    def run_updater(self, *args, suite=False, unavailable="never-match", status="404", tags=False):
        env = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "UPDATE_NVIDIA_IN_NIX_SHELL": "1",
            "TRACE": str(self.trace),
            "CANDIDATE": CANDIDATE,
            "UNAVAILABLE": unavailable,
            "STATUS": status,
            "TAGS": "1" if tags else "0",
        }
        env.pop("GITHUB_TOKEN", None)
        env.pop("GH_TOKEN", None)
        engine = REPO_ROOT / "ab/repo/update"
        command = (["bash", engine / "update.sh", engine / "tests/policy.json",
                    engine / "tests/empty-images.nix", "--repo", self.repo]
                   if suite else ["bash", self.unit / "update.sh"])
        return subprocess.run(
            [*command, *args],
            check=False,
            capture_output=True,
            text=True,
            env=env,
            timeout=15,
        )

    def assert_artifacts_checked(self, lines, operation):
        self.assertEqual(len(lines), len(ARTIFACTS))
        for line, artifact in zip(lines, ARTIFACTS, strict=True):
            self.assertTrue(line.startswith(f"{operation} "), line)
            self.assertIn(artifact, line)
            self.assertIn(CANDIDATE, line)

    def test_missing_artifact_skips_update_and_later_updaters_continue(self):
        later = self.repo / "lib/ext/zzz-later"
        later.mkdir()
        (later / "sources.nix").write_text("{}\n")
        script = later / "update.sh"
        script.write_text(f"#!{shutil.which('bash')}\nprintf 'later updater ran\\n'\n")
        script.chmod(0o755)

        result = self.run_updater("--only-ext", suite=True, unavailable="NVIDIA/nvidia-")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("later updater ran", result.stdout)
        self.assertIn(f"NVIDIA {CANDIDATE} is missing", result.stderr)
        self.assertIn(f"keeping {CURRENT}", result.stderr)
        for artifact in ARTIFACTS[2:]:
            self.assertIn(f"HTTP 404: https://github.com/NVIDIA/{artifact}/", result.stderr)
        self.assert_artifacts_checked(self.trace.read_text().splitlines(), "head")
        self.assertEqual(self.source.read_text(), self.initial)

    def test_missing_runfile_is_reported_without_offering_update(self):
        result = self.run_updater("--report", unavailable="download.nvidia.com")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"keeping {CURRENT}", result.stderr)
        self.assertIn("HTTP 404: https://us.download.nvidia.com/", result.stderr)
        self.assertNotIn("->", result.stdout)
        self.assert_artifacts_checked(self.trace.read_text().splitlines(), "head")
        self.assertEqual(self.source.read_text(), self.initial)

    def test_all_artifacts_checked_before_any_prefetch(self):
        result = self.run_updater("--version", CANDIDATE)

        self.assertEqual(result.returncode, 0, result.stderr)
        lines = self.trace.read_text().splitlines()
        self.assert_artifacts_checked(lines[: len(ARTIFACTS)], "head")
        self.assert_artifacts_checked(lines[len(ARTIFACTS) :], "prefetch")
        updated = self.source.read_text()
        self.assertIn(f'version = "{CANDIDATE}";', updated)
        self.assertEqual(updated.count('"sha256-test"'), 4)

    def test_missing_aux_tag_pins_nearest_tag(self):
        result = self.run_updater(
            "--version",
            CANDIDATE,
            unavailable=f"nvidia-settings/archive/{CANDIDATE}.tar.gz",
            tags=True,
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"note: nvidia-settings has no {CANDIDATE} tag", result.stderr)
        self.assertIn("settings/archive/595.112.07.tar.gz", self.trace.read_text())
        updated = self.source.read_text()
        self.assertIn(f'version = "{CANDIDATE}";', updated)
        self.assertIn('settingsVersion = "595.112.07";', updated)
        self.assertNotIn("persistencedVersion", updated)

    def test_explicit_aux_version_skips_tag_lookup(self):
        result = self.run_updater(
            "--version",
            CANDIDATE,
            "--settings-version",
            "580.196.11",
            unavailable=f"nvidia-settings/archive/{CANDIDATE}.tar.gz",
            tags=True,
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(f"nvidia-settings/archive/{CANDIDATE}.tar.gz", self.trace.read_text())
        self.assertIn('settingsVersion = "580.196.11";', self.source.read_text())

    def test_incomplete_release_fails_for_explicit_requests(self):
        for args in (("--version", CANDIDATE), ("--branch", "production"), ("--force",)):
            with self.subTest(args=args):
                result = self.run_updater(*args, unavailable="nvidia-settings", status="410")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("HTTP 410", result.stderr)
                self.assertNotIn("keeping", result.stderr)
                self.assertNotIn("prefetch", self.trace.read_text())
                self.assertEqual(self.source.read_text(), self.initial)

    def test_service_errors_fail_even_in_automatic_mode(self):
        for status in ("403", "503", "timeout"):
            with self.subTest(status=status):
                result = self.run_updater(unavailable="nvidia-settings", status=status)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Could not check", result.stderr)
                self.assertNotIn("keeping", result.stderr)
                self.assertNotIn("prefetch", self.trace.read_text())
                self.assertEqual(self.source.read_text(), self.initial)

    def test_report_shows_complete_release(self):
        result = self.run_updater("--report", "--color=never")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"{CURRENT} -> {CANDIDATE}", result.stdout)
        self.assert_artifacts_checked(self.trace.read_text().splitlines(), "head")

    def test_explicit_version_report_is_offline(self):
        result = self.run_updater("--report", "--version", CANDIDATE)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"{CURRENT} -> {CANDIDATE}", result.stdout)
        self.assertFalse(self.trace.exists())

    def test_current_pin_skips_artifact_checks(self):
        result = self.run_updater("--version", CURRENT)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("skipping prefetch", result.stdout)
        self.assertFalse(self.trace.exists())
        self.assertEqual(self.source.read_text(), self.initial)


if __name__ == "__main__":
    unittest.main()
