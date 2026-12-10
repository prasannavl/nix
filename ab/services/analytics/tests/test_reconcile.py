import json
import sqlite3
import unittest

from adapters.goatcounter.reconcile import reconcile_collection


class ReportCollectionTests(unittest.TestCase):
    def test_managed_bits_only_and_idempotent(self):
        # Native GoatCounter 2.7 settings, including a flag unknown to the reconciler.
        sessions, size, language, hits, other = 128, 8, 64, 256, 1024
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.execute("CREATE TABLE sites(site_id INTEGER PRIMARY KEY, settings TEXT)")
        for initial, manage_language, manage_hits, expected in [
            (sessions | size | other, False, True, sessions | size | hits | other),
            (sessions | hits, None, False, sessions),
            (hits, None, False, 1),  # No flags: native CollectNothing, not "unset".
            (1, None, True, hits),  # Don't enable Sessions if it was off.
            (sessions | hits, True, None, sessions | hits | language),
            (sessions | hits | language, False, None, sessions | hits),
            (sessions | hits, None, None, sessions | hits),
        ]:
            with self.subTest(initial=initial, language=manage_language, hits=manage_hits):
                db.execute("INSERT OR REPLACE INTO sites VALUES (1, ?)",
                           (json.dumps({"collect": initial, "public": "public"}),))
                reconcile_collection(db, 1, manage_language, manage_hits)
                saved = db.execute("SELECT settings FROM sites WHERE site_id=1").fetchone()[0]
                self.assertEqual(json.loads(saved), {"collect": expected, "public": "public"})
                changes = db.total_changes
                reconcile_collection(db, 1, manage_language, manage_hits)
                self.assertEqual(db.total_changes, changes)
