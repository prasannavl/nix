"""Retained wrappers agree with their own root inputs, without fixed repo values."""

import importlib.util
import os
import sys
import json
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[5]
SUPPORT = Path(os.environ["AZ_UPDATE_SUPPORT"])
sys.path.insert(0, str(SUPPORT))
SPEC = importlib.util.spec_from_file_location(
    "update_helper_repository", SUPPORT / "helper.py"
)
HELPER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(HELPER)
LAYOUT = json.loads(subprocess.check_output([
    "nix-instantiate", "--eval", "--strict", "--json", ROOT / "lib/update-policy.nix", "-A", "childFlakes",
]))


class RepositoryWrapperTests(unittest.TestCase):
    def test_retained_wrapper_refs_match_their_root(self):
        urls = HELPER.root_urls(ROOT, LAYOUT["inputs"])
        for path in HELPER.discover_wrappers(ROOT, LAYOUT):
            with self.subTest(wrapper=path.relative_to(ROOT)):
                text = path.read_text()
                self.assertEqual(HELPER.update_wrapper(text, urls, LAYOUT["inputs"]), text)


if __name__ == "__main__":
    unittest.main()
