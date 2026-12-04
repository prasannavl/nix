"""Profile policy tests (mock D-Bus)."""

import runpy
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from unittest.mock import Mock

from gi.repository import GLib

policy = runpy.run_path(sys.argv.pop(1))


class AutoProfileTest(unittest.TestCase):
    def setUp(self):
        self.log = self.enterContext(redirect_stdout(StringIO()))
        self.errors = self.enterContext(redirect_stderr(StringIO()))
        self.bus = Mock()
        self.upower = Mock()
        self.profiles = Mock()
        self.upower.get_name_owner.return_value = ":1.1"
        self.profiles.get_name_owner.return_value = ":1.2"
        self.source = False
        self.active = "performance"
        self.holds = []
        self.upower.get_cached_property.side_effect = lambda _: (
            None if self.source is None else GLib.Variant("b", self.source)
        )
        self.bus.call_sync.side_effect = self.call
        self.writes = []
        self.auto = policy["AutoProfile"](self.bus, self.upower, self.profiles)

    def call(self, owner, _path, _interface, method, args, *_):
        self.assertEqual(owner, ":1.2")
        if method == "GetAll":
            self.assertEqual(args.unpack(), (policy["PPD"],))
            return GLib.Variant(
                "(a{sv})",
                (
                    {
                        "ActiveProfile": GLib.Variant("s", self.active),
                        "ActiveProfileHolds": GLib.Variant("aa{sv}", self.holds),
                    },
                ),
            )
        self.assertEqual(method, "Set")
        interface, prop, profile = args.unpack()
        self.assertEqual((interface, prop), (policy["PPD"], "ActiveProfile"))
        self.writes.append(profile)
        self.active = profile

    def observe(self, source):
        self.source = source
        self.auto.reconcile()

    def test_only_source_edges_act(self):
        self.observe(False)
        self.active = "power-saver"
        self.observe(False)
        self.bus.call_sync.assert_not_called()
        self.active = "performance"
        self.observe(True)
        self.active = "performance"
        self.observe(True)
        self.assertEqual(self.active, "performance")
        self.observe(False)
        self.assertEqual(self.writes, ["power-saver", "balanced"])
        self.assertEqual(
            self.log.getvalue().splitlines(),
            [
                "AC -> battery: profile performance -> power-saver",
                "battery -> AC: profile performance -> balanced",
            ],
        )

    def test_skips_matching_profile(self):
        self.observe(False)
        self.active = "power-saver"
        self.observe(True)
        self.assertEqual(self.bus.call_sync.call_count, 1)
        self.assertEqual(self.writes, [])
        self.assertEqual(
            self.log.getvalue(), "AC -> battery: kept power-saver (already selected)\n"
        )

    def test_hold_is_not_replayed(self):
        self.observe(False)
        self.holds = [{}]
        self.observe(True)
        self.holds = []
        self.observe(True)
        self.assertEqual(self.writes, [])
        self.assertEqual(
            self.log.getvalue(),
            "AC -> battery: kept performance (profile held; wanted power-saver)\n",
        )

    def test_new_upower_owner_only_establishes_baseline(self):
        self.observe(False)
        self.upower.get_name_owner.return_value = ":1.99"
        self.observe(True)
        self.bus.call_sync.assert_not_called()
        self.observe(False)
        self.assertEqual(self.writes, ["balanced"])

    def test_missing_source_requires_a_fresh_baseline(self):
        self.observe(False)
        self.observe(None)
        self.observe(True)
        self.bus.call_sync.assert_not_called()

    def test_missing_profile_daemon_does_not_queue_change(self):
        self.observe(False)
        self.profiles.get_name_owner.return_value = None
        self.observe(True)
        self.profiles.get_name_owner.return_value = ":1.2"
        self.observe(True)
        self.bus.call_sync.assert_not_called()
        self.assertEqual(
            self.log.getvalue(),
            "AC -> battery: skipped power-saver (power-profiles-daemon unavailable)\n",
        )

    def test_failed_write_is_not_retried(self):
        self.observe(False)

        def fail_set(*args):
            if args[3] == "Set":
                raise GLib.Error("daemon vanished\n during write")
            return self.call(*args)

        self.bus.call_sync.side_effect = fail_set
        self.observe(True)
        self.observe(True)
        self.assertEqual(self.bus.call_sync.call_count, 2)
        self.assertEqual(self.log.getvalue(), "")
        self.assertEqual(
            self.errors.getvalue(),
            "AC -> battery: request for power-saver failed (daemon vanished during write)\n",
        )


if __name__ == "__main__":
    unittest.main()
