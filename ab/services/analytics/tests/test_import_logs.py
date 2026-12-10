import contextlib
import importlib.util
import io
import os
import shutil
import fcntl
import http.server
import threading
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "import_logs", Path(__file__).resolve().parents[1] / "adapters/goatcounter/import_logs.py"
)
import maintenance

importer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(importer)
reader = importer.log_reader
umami_path = Path(os.environ.get(
    "UMAMI_IMPORT_SCRIPT",
    Path(__file__).resolve().parents[1] / "adapters/umami/import_logs.py",
))
umami_spec = importlib.util.spec_from_file_location("umami_import_logs", umami_path)
umami = importlib.util.module_from_spec(umami_spec)
umami_spec.loader.exec_module(umami)
WEBSITE_ID = "e4064c47-53c3-4d31-8572-5c08390cae56"


def record(path="/docs/"):
    return (
        json.dumps(
            {
                "time": "2026-11-30T10:20:30+00:00",
                "path": path,
                "ip": "192.0.2.1",
                "user_agent": "Test Browser",
                "referrer": "https://example.test/path?private=value",
            }
        ).encode()
        + b"\n"
    )


class ImportTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.log = self.root / "access.jsonl"
        self.log.write_bytes(record())
        self.key = self.root / "key"
        self.key.write_text("private-test-key\n")
        self.state = self.root / "state"
        self.config = {
            "logFile": str(self.log),
            "siteHost": "stats.localhost",
            "address": "127.0.0.1",
            "port": 39320,
        }
        self.sent = []

    def run_import(self, delivery=None, **kwargs):
        def accept(config, hits, key):
            self.assertEqual(key, "private-test-key")
            self.sent.extend(hits)

        with patch.object(importer, "deliver", delivery or accept):
            importer.run(self.config, self.state, self.key, **kwargs)

    def test_cursor_source_is_stable_for_reader_and_maintenance(self):
        # Non-identity settings must neither reset a reader nor veto safe pruning.
        original = dict(self.config)
        self.config["runtimeOption"] = "not part of the v1 cursor"
        self.run_import()
        fact = {"adapter": "goatcounter", "statePath": "state", "settings": self.config}
        state = maintenance.state_for(fact, self.root)
        self.assertEqual(state["source"], original)
        self.run_import()
        self.assertEqual(len(self.sent), 1)
        self.config["siteHost"] = "other.localhost"
        self.assertIsNone(maintenance.state_for(fact, self.root))
        with self.assertRaises(reader.ImportFailure):
            self.run_import()

    def test_resume_and_referrer_minimization(self):
        self.run_import()
        self.run_import()
        with self.log.open("ab") as stream:
            stream.write(record("/second/"))
        self.run_import()
        self.assertEqual([hit["path"] for hit in self.sent], ["/docs/", "/second/"])
        self.assertEqual(self.sent[0]["referrer"], "https://example.test")
        self.assertNotIn("private-test-key", (self.state / "state.json").read_text())

    def test_optional_language_metadata_and_collector_opt_in(self):
        original = json.loads(record())
        self.assertNotIn("language", reader.pageview(json.dumps(original)))
        for value in ("", None, 1, "en-US", "en;q=0.5", "en,ko", "en\x00", "x" * 100):
            self.assertNotIn("language", reader.pageview(json.dumps(original | {"language": value})))
        hit = reader.pageview(json.dumps(original | {"language": "EN"}))
        self.assertEqual(hit["language"], "en")
        with patch.object(reader, "post_json") as post:
            importer.deliver(self.config, [hit], "test-key")
            self.assertNotIn("language", post.call_args.args[2]["hits"][0])
            importer.deliver(self.config | {"collectLanguage": True}, [hit, reader.pageview(record())], "test-key")
            hits = post.call_args.args[2]["hits"]
            self.assertEqual(hits[0]["language"], "en")
            self.assertNotIn("language", hits[1])

    def test_browser_batches_expand_without_splitting_source_records(self):
        original = json.loads(record())
        received = int(reader.parse_stamp(original["time"]).timestamp())
        routes = ["/az", "/az/why"]
        self.config["browserRoutes"] = routes
        row = original | {
            "kind": "pageview.batch",
            "batch": json.dumps([
                ["/az", received - 100, "https://example.test/private?secret=value"],
                ["/az/why", received],
                ["/not-enrolled", received],
                ["/az", received - 86401],
                ["/az", True],
            ]),
        }
        encoded = json.dumps(row).encode() + b"\n"
        self.log.write_bytes(record() + encoded + record("/after"))
        identity = reader.cursor_source("goatcounter", self.config)
        sent = []
        reader.run(self.config, self.state, identity, sent.append, batch_size=2)
        self.assertEqual([len(batch) for batch in sent], [1, 2, 1])
        hits = [hit for batch in sent for hit in batch]
        self.assertEqual([hit["path"] for hit in hits], ["/docs/", "/az", "/az/why", "/after"])
        self.assertEqual(hits[1]["time"], reader.datetime.datetime.fromtimestamp(
            received - 100, reader.datetime.timezone.utc).isoformat())
        self.assertEqual(hits[1]["referrer"], "https://example.test")
        self.assertTrue(hits[1]["delayed"])
        self.assertNotIn("delayed", hits[2])
        reader.run(self.config, self.state, identity, sent.append, batch_size=2)
        self.assertEqual(len(sent), 3)
        with patch.object(reader, "post_json") as post:
            importer.deliver(self.config, hits, "test-key")
            self.assertNotIn("ip", post.call_args.args[2]["hits"][1])
        state = json.loads((self.state / "state.json").read_text())
        self.assertEqual(sum(c["skipped"] for c in state["cursors"].values()), 0)
        for malformed in ("{", "[]", "[1]", json.dumps([["/az", received]] * 17)):
            self.assertEqual(reader.pageviews(json.dumps(row | {"batch": malformed}), set(routes)), [])

    def test_browser_screen_width_is_optional_and_retained_for_offline_hits(self):
        row = json.loads(record())
        now = int(reader.parse_stamp(row["time"]).timestamp())
        batch = [["/az", now], ["/az", now, "https://example.test"],
                 ["/az", now, 390], ["/az", now - 300, "https://example.test", 1920],
                 ["/az", now, 32767], ["/az", now, 32768]]
        def read(events):
            return reader.pageviews(json.dumps(row | {
                "kind": "pageview.batch", "batch": json.dumps(events),
            }), {"/az"})
        hits = read(batch)
        self.assertEqual([hit.get("width") for hit in hits], [None, None, 390, 1920, 32767, None])
        self.assertEqual(read([["/az", now, True], ["/az", now, 390, 844]]), [])
        with patch.object(reader, "post_json") as post:
            importer.deliver(self.config, [reader.pageview(record()), *hits], "test-key")
            counts = post.call_args.args[2]["hits"]
        self.assertEqual([hit.get("size") for hit in counts], [None, None, None, "390", "1920", "32767", None])
        self.assertNotIn("ip", counts[4])
        self.assertEqual(counts[4]["ref"], "https://example.test")

    def test_telemetry_admission_uses_budget_without_pruning_data(self):
        marker = self.log.with_name("." + self.log.name + ".telemetry-paused")
        log = {"pauseFile": str(marker)}
        settings = {"maxBytes": 100, "minFreeBytes": 1}
        self.assertTrue(maintenance.update_admission(log, settings, 100))
        self.assertTrue(marker.is_file())
        self.assertTrue(self.log.is_file())
        self.assertFalse(maintenance.update_admission(log, settings, 99))
        self.assertFalse(marker.exists())

    def test_background_pressure_backoff_releases_lock_and_drains(self):
        self.config["background"] = True
        self.log.write_bytes(record() * 4)
        identity = reader.cursor_source("goatcounter", self.config)
        sent = []
        sleeps = []
        def wait(seconds):
            sleeps.append(seconds)
            if (self.state / "lock").exists():
                with (self.state / "lock").open("rb") as lock:
                    fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
        with patch.object(reader, "pressure_high", side_effect=[True, True, False, False]), \
                patch.object(reader.time, "sleep", side_effect=wait):
            reader.run(self.config, self.state, identity, sent.append, batch_size=2)
        self.assertEqual([len(batch) for batch in sent], [2, 2])
        self.assertEqual(sleeps[:3], [2, 2, 4])
        self.assertIsNone(json.loads((self.state / "state.json").read_text())["pending"])

    def test_untrusted_referrer_cannot_poison_ingestion(self):
        for referrer in (
            "https://example.test:invalid",
            "https://[invalid",
            "https://user:secret@example.test/path",
            "https://@example.test/path",
            "https://example.test:0",
            "https://bad host.test/path",
            "https://example..test/path",
            "https://example.test\\@other.test/path",
        ):
            row = json.loads(record())
            row["referrer"] = referrer
            self.assertEqual(reader.pageview(json.dumps(row))["referrer"], "")
        row["referrer"] = "http://[::1]:8080/path?secret=value"
        self.assertEqual(reader.pageview(json.dumps(row))["referrer"], "http://[::1]:8080")

    def test_client_fields_fit_upstream_limits(self):
        self.assertIsNone(reader.pageview(record("/" + "x" * 3000)))
        row = json.loads(record("/" + "x" * 2047))
        row["user_agent"] = "é" * 1000
        row["referrer"] = "https://" + "x" * 3000 + ".test/path"
        hit = reader.pageview(json.dumps(row))
        self.assertEqual(len(hit["path"].encode()), 2048)
        self.assertEqual(len(hit["user_agent"].encode()), 512)
        self.assertEqual(hit["referrer"], "")
        row["user_agent"] = "bad\x00agent\x7f"
        self.assertEqual(reader.pageview(json.dumps(row))["user_agent"], "bad agent ")
        self.assertIn(
            "�",
            reader.pageview(record().replace(b"Test Browser", b"Browser \xff"))[
                "user_agent"
            ],
        )

    def test_renamed_logs_resume_and_old_writer_caught_up(self):
        self.run_import()
        rotated = self.log.with_suffix(".jsonl.1")
        self.log.rename(rotated)
        self.log.write_bytes(record("/new/"))
        with rotated.open("ab") as stream:
            stream.write(record("/late/"))
        self.run_import()
        self.run_import()
        self.assertEqual(
            [hit["path"] for hit in self.sent], ["/docs/", "/late/", "/new/"]
        )

    def test_ambiguous_submission_is_not_retried(self):
        def uncertain(config, hits, key):
            self.sent.extend(hits)
            raise reader.ImportFailure("collector response unavailable")

        with self.assertRaises(reader.ImportFailure):
            self.run_import(uncertain)
        with self.assertRaisesRegex(reader.ImportFailure, "unresolved batch"):
            self.run_import()
        self.assertEqual(len(self.sent), 1)
        with contextlib.redirect_stdout(io.StringIO()):
            self.run_import(resolve="accept")
        self.run_import()
        self.assertEqual(len(self.sent), 1)

    def test_connection_failure_before_sending_can_retry(self):
        def offline(config, hits, key):
            raise reader.CollectorUnavailable("collector unavailable before sending")

        with self.assertRaises(reader.CollectorUnavailable):
            self.run_import(offline)
        self.run_import()
        self.assertEqual(len(self.sent), 1)

    def test_explicit_retry_after_proven_nonacceptance(self):
        def reject(config, hits, key):
            raise reader.ImportFailure("collector returned HTTP 401")

        with self.assertRaises(reader.ImportFailure):
            self.run_import(reject)
        with contextlib.redirect_stdout(io.StringIO()):
            self.run_import(resolve="retry")
        self.run_import()
        self.assertEqual(len(self.sent), 1)

    def test_partial_record_waits_for_completion(self):
        self.log.write_bytes(record()[:-1])
        self.run_import()
        self.assertEqual(self.sent, [])
        with self.log.open("ab") as stream:
            stream.write(b"\n")
        self.run_import()
        self.assertEqual(len(self.sent), 1)

    def test_observed_partial_tail_must_survive(self):
        self.run_import()
        consumed = self.log.stat().st_size
        with self.log.open("ab") as stream:
            stream.write(record("/late/")[:-1])
        self.run_import()
        with self.log.open("r+b") as stream:
            stream.truncate(consumed)
        with self.assertRaisesRegex(reader.ImportFailure, "truncated"):
            self.run_import()

    def test_rotation_to_idle_file_allows_acknowledged_cleanup(self):
        self.run_import()
        rotated = self.log.with_suffix(".jsonl.1")
        self.log.rename(rotated)
        self.log.touch()
        self.run_import()
        rotated.unlink()  # Reopened, fully consumed and no late writer.
        self.log.write_bytes(record("/new/"))
        self.run_import()
        self.assertEqual([hit["path"] for hit in self.sent], ["/docs/", "/new/"])

    def test_large_input_is_batched(self):
        self.log.write_bytes(record() * 501)
        self.run_import()
        self.run_import()
        self.assertEqual(len(self.sent), 501)

    def test_truncation_refused(self):
        self.run_import()
        self.log.write_bytes(b"")
        with self.assertRaisesRegex(reader.ImportFailure, "truncated"):
            self.run_import()

    def test_same_size_replacement_refused(self):
        self.run_import()
        self.log.write_bytes(record("/news/"))
        with self.assertRaisesRegex(reader.ImportFailure, "content changed"):
            self.run_import()

    def test_health_verifies_active_and_rotated_cursor_prefixes(self):
        fact = {"adapter": "goatcounter", "settings": self.config, "statePath": "state"}
        self.run_import()
        rotated = self.log.with_suffix(".jsonl.1")
        self.log.rename(rotated)
        self.log.write_bytes(record())
        self.run_import()
        state = self.state / "state.json"
        original = state.read_bytes()
        for path in (self.log, rotated):
            with self.subTest(path=path):
                path.write_bytes(record("/news/"))  # Same inode and byte count.
                health = maintenance.health(fact, self.root)
                self.assertEqual(health["state_valid"], 0)
                self.assertNotIn("lag_bytes", health)
                self.assertEqual(state.read_bytes(), original)
                path.write_bytes(record())
        with self.log.open("ab") as stream:
            stream.write(record("/next/"))
        health = maintenance.health(fact, self.root)
        self.assertEqual(health["state_valid"], 1)
        self.assertEqual(health["lag_bytes"], len(record("/next/")))

    def test_missing_active_drains_rotation_without_reporting_success(self):
        self.run_import()
        marker = self.state / "last-success"
        os.utime(marker, (123, 123))
        rotated = self.log.with_suffix(".jsonl.1")
        self.log.rename(rotated)
        with rotated.open("ab") as stream:
            stream.write(record("/late/"))
        with self.assertRaisesRegex(reader.ImportFailure, "active log missing"):
            self.run_import()
        fact = {"adapter": "goatcounter", "settings": self.config, "statePath": "state"}
        report = maintenance.health(fact, self.root)
        self.assertEqual((report["active_present"], report["state_valid"]), (0, 0))
        self.assertNotIn("lag_bytes", report)
        self.assertEqual(report["last_success_timestamp_seconds"], 123)
        self.log.touch()
        self.run_import()
        report = maintenance.health(fact, self.root)
        self.assertEqual((report["active_present"], report["state_valid"], report["lag_bytes"]), (1, 1, 0))
        self.assertEqual([hit["path"] for hit in self.sent], ["/docs/", "/late/"])

    def test_malformed_cursor_cannot_request_an_unbounded_fingerprint(self):
        self.run_import()
        path = self.state / "state.json"
        state = json.loads(path.read_text())
        state["cursors"][state["active"]]["prefix_size"] = -1
        reader.save(path, state)
        fact = {"adapter": "goatcounter", "settings": self.config, "statePath": "state"}
        with patch.object(reader, "fingerprint", side_effect=AssertionError("unexpected read")):
            self.assertEqual(maintenance.health(fact, self.root)["state_valid"], 0)
            with self.assertRaisesRegex(reader.ImportFailure, "invalid cursor prefix"):
                self.run_import()

    def test_corrupt_line_does_not_advance(self):
        self.log.write_bytes(b"{invalid}\n")
        with self.assertRaisesRegex(reader.ImportFailure, "invalid telemetry record"):
            self.run_import()
        self.assertEqual(self.sent, [])

    def test_config_cannot_retarget_existing_cursor(self):
        self.run_import()
        self.config["siteHost"] = "different.localhost"
        with self.assertRaisesRegex(reader.ImportFailure, "source differs"):
            self.run_import()

    def test_protected_routes_excluded(self):
        for path in (
            "/oauth2/callback",
            "/_uauth/authorize-approved",
            "/api/early-access",
            "/auth",
            "/internal/status",
        ):
            self.assertIsNone(reader.pageview(record(path)))
        self.assertIsNotNone(reader.pageview(record("/api-docs/")))

    def test_client_paths_do_not_stall_feed(self):
        invalid_paths = (
            "/?token=private", "/#token", "//example.test/", "/bad\npath",
            "/a/../api/report", "/%61pi/report", "/%2e%2e/internal/report",
            "/api%2Freport", "/foo//bar", "/%00", "/a%3Fb", "/bad%escape",
            "/a%5Cb", "/bad%FF", "/bad path", "/" + "x" * 3000,
        )
        for path in invalid_paths:
            self.assertIsNone(reader.pageview(record(path)), path)
        # Legacy log with many escapable header bytes: still bounded and valid.
        row = json.loads(record("/legacy/"))
        row["user_agent"] = "\x00" * 8000
        legacy = json.dumps(row).encode() + b"\n"
        self.assertGreater(len(legacy), 32768)
        data = record("/first/") + b"".join(record(path) for path in invalid_paths)
        data += legacy + record("/docs/%E6%97%A5")
        self.log.write_bytes(data)
        with contextlib.redirect_stderr(io.StringIO()) as messages:
            self.run_import()
            self.run_import()
        self.assertEqual([hit["path"] for hit in self.sent], ["/first/", "/legacy/", "/docs/%E6%97%A5"])
        self.assertIn(f"Skipped {len(invalid_paths)} ineligible", messages.getvalue())
        self.assertNotIn("token", messages.getvalue())
        cursor = next(iter(json.loads((self.state / "state.json").read_text())["cursors"].values()))
        self.assertEqual(cursor["offset"], len(data))
        self.assertEqual(cursor["skipped"], len(invalid_paths))

    def test_corrupt_producer_facts_still_stop(self):
        for field, value in (("time", "invalid"), ("ip", "invalid"), ("path", 42)):
            row = json.loads(record())
            row[field] = value
            with self.assertRaisesRegex(reader.ImportFailure, "invalid telemetry record"):
                reader.pageview(json.dumps(row))

    def test_skips_are_committed_with_pending_batch_resolution(self):
        self.log.write_bytes(record("//") + record("/ok/"))
        def ambiguous(*args):
            raise reader.ImportFailure("uncertain")
        with self.assertRaises(reader.ImportFailure):
            self.run_import(ambiguous)
        state = json.loads((self.state / "state.json").read_text())
        self.assertEqual(next(iter(state["cursors"].values()))["offset"], 0)
        self.assertEqual(state["pending"]["next"]["skipped"], 1)
        with contextlib.redirect_stdout(io.StringIO()):
            self.run_import(resolve="accept")
        self.run_import()
        state = json.loads((self.state / "state.json").read_text())
        cursor = next(iter(state["cursors"].values()))
        self.assertEqual(cursor["skipped"], 1)
        self.assertEqual(cursor["offset"], self.log.stat().st_size)
        self.assertEqual(self.sent, [])

    def test_oversized_structural_record_preserves_cursor(self):
        self.log.write_bytes(b"x" * (reader.MAX_LINE + 1) + b"\n")
        with self.assertRaisesRegex(reader.ImportFailure, "record too large"):
            self.run_import()
        state = json.loads((self.state / "state.json").read_text())
        self.assertEqual(next(iter(state["cursors"].values()))["offset"], 0)

    def test_active_file_removal_is_not_silently_skipped(self):
        self.run_import()
        self.log.rename(self.root / "unretained")  # Absent, without relying on inode reuse.
        self.log.write_bytes(record("/new/"))
        with self.assertRaisesRegex(reader.ImportFailure, "disappeared"):
            self.run_import()

    def test_private_destination_port_range(self):
        path = self.root / "collector.json"
        args = ["import", "--config", str(path), "--state", str(self.state)]
        cases = [(1, True), (80, True), (65535, True), (True, False), (0, False), (65536, False)]
        with patch.object(reader.sys, "argv", args), patch.object(reader.os, "umask"):
            for port, valid in cases:
                with self.subTest(port=port), contextlib.redirect_stderr(io.StringIO()):
                    path.write_text(json.dumps(self.config | {"port": port}))
                    status = reader.cli(lambda *args: None, lambda config: None)
                    self.assertEqual(status, 0 if valid else 1)

    def test_private_transport_and_no_redirect_following(self):
        captured = []

        class Collector(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                captured.append(
                    (
                        self.path,
                        dict(self.headers),
                        self.rfile.read(int(self.headers["Content-Length"])),
                    )
                )
                self.send_response(202 if len(captured) == 1 else 302)
                self.send_header("Location", "http://example.invalid/")
                self.end_headers()

            def log_message(self, *args):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Collector)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            config = self.config | {"port": server.server_port}
            importer.deliver(config, [reader.pageview(record())], "test-key")
            with self.assertRaisesRegex(reader.ImportFailure, "HTTP 302"):
                importer.deliver(config, [], "test-key")
        finally:
            server.shutdown()
            server.server_close()
            thread.join()
        self.assertEqual(len(captured), 2)
        path, headers, body = captured[0]
        self.assertEqual(path, "/api/v0/count")
        self.assertEqual(headers["Host"], "stats.localhost")
        self.assertEqual(headers["Authorization"], "Bearer test-key")
        self.assertEqual(json.loads(body)["hits"][0]["path"], "/docs/")

    def test_umami_repeat_views_keep_observed_time_and_width(self):
        config = {"websiteId": WEBSITE_ID, "hostname": "site.test"}
        first = reader.pageview(record("/az/"))
        replayed = first | {"width": 390, "delayed": True, "time": "2026-11-30T08:00:00Z"}
        ack = json.dumps({"size": 2, "processed": 2, "errors": 0, "details": []})
        with patch.object(reader, "post_json", return_value=ack) as post:
            umami.deliver(config, [first, replayed])
        events = post.call_args.args[2]
        self.assertEqual([e["payload"]["url"] for e in events], ["/az/", "/az/"])
        self.assertNotIn("screen", events[0]["payload"])
        self.assertEqual(events[0]["payload"]["ip"], first["ip"])
        self.assertEqual(events[1]["payload"]["screen"], "390")
        self.assertEqual(events[1]["payload"]["timestamp"], 1796025600)
        self.assertNotIn("ip", events[1]["payload"])

    def test_umami_rejects_inconsistent_or_malformed_acks(self):
        config = {"websiteId": WEBSITE_ID, "hostname": "site.test"}
        hit = reader.pageview(record())
        ack = {"size": 1, "processed": 1, "errors": 0, "details": []}
        for body in (
            b"not json",
            json.dumps({k: v for k, v in ack.items() if k != "details"}),
            json.dumps(ack | {"details": [{"index": 0}]}),
            json.dumps(ack | {"size": True}),
            json.dumps(ack | {"processed": 1.0}),
            json.dumps(ack | {"errors": False}),
        ):
            with self.subTest(body=body), patch.object(reader, "post_json", return_value=body):
                with self.assertRaisesRegex(reader.ImportFailure, "delivery unresolved"):
                    umami.deliver(config, [hit])

    def test_truncated_umami_ack_stays_pending(self):
        requests = []

        class Collector(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                requests.append(self.path)
                self.rfile.read(int(self.headers["Content-Length"]))
                body = b'{"size":1,"processed":1,"errors":0,"details":[]}'
                self.send_response(200)
                self.send_header("Content-Length", str(len(body) + 1))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Collector) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            config = self.config | {
                "port": server.server_port,
                "hostname": "site.test",
                "websiteId": WEBSITE_ID,
            }
            try:
                with self.assertRaisesRegex(reader.ImportFailure, "response incomplete"):
                    umami.run(config, self.state)
                with self.assertRaisesRegex(reader.ImportFailure, "unresolved batch"):
                    umami.run(config, self.state)
            finally:
                server.shutdown()
                thread.join()
        self.assertEqual(requests, ["/api/batch"])

    def test_shared_log_independent_collectors_and_partial_acceptance(self):
        self.log.write_bytes(record("/first/") + record("/second/"))
        captured = {"goatcounter": [], "umami": []}

        class Collector(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                if self.path == "/api/v0/count":
                    captured["goatcounter"].append(data["hits"])
                    self.send_response(202)
                    self.end_headers()
                elif self.path == "/api/batch":
                    captured["umami"].append(data)
                    partial = len(captured["umami"]) == 1
                    self.send_response(200)
                    self.end_headers()
                    error = {"message": "Website not found.", "code": "bad-request", "status": 400}
                    self.wfile.write(json.dumps({
                        "size": len(data),
                        "processed": len(data) - int(partial),
                        "errors": int(partial),
                        "details": [{"index": 1, "response": {"error": error}}] if partial else [],
                    }).encode())
                else:
                    self.send_response(404)
                    self.end_headers()

            def log_message(self, *args):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Collector)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            goat_config = self.config | {"port": server.server_port}
            umami_config = {
                "logFile": str(self.log),
                "address": "127.0.0.1",
                "port": server.server_port,
                "websiteId": WEBSITE_ID,
                "hostname": "site.test",
            }
            other_state = self.root / "umami-state"
            importer.run(goat_config, self.state, self.key)
            with self.assertRaisesRegex(reader.ImportFailure, "not fully accepted"):
                umami.run(umami_config, other_state)
            with self.log.open("ab") as stream:
                stream.write(record("/third/"))
            importer.run(goat_config, self.state, self.key)
            with self.assertRaisesRegex(reader.ImportFailure, "unresolved batch"):
                umami.run(umami_config, other_state)
            self.assertEqual(len(captured["umami"]), 1)
            self.assertEqual(
                [hit["path"] for batch in captured["goatcounter"] for hit in batch],
                ["/first/", "/second/", "/third/"],
            )
            # Explicitly reconcile the ambiguous batch; never resend it blindly.
            with contextlib.redirect_stdout(io.StringIO()):
                umami.run(umami_config, other_state, resolve="accept")
            umami.run(umami_config, other_state)
            first = captured["umami"][0][0]["payload"]
            self.assertEqual(first["url"], "/first/")
            self.assertEqual(first["hostname"], "site.test")
            self.assertEqual(first["ip"], "192.0.2.1")
            self.assertEqual(first["userAgent"], "Test Browser")
            self.assertEqual(first["referrer"], "https://example.test")
            self.assertEqual(first["timestamp"], 1796034030)  # UTC epoch seconds
            self.assertEqual([item["payload"]["url"] for item in captured["umami"][1]], ["/third/"])
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_retention_requires_closed_writer_and_every_reader(self):
        first = self.root / "abird/goatcounter/first"
        second = self.root / "abird/umami/second"
        maintenance_state = self.root / "maintenance"
        umami_config = {
            "logFile": str(self.log),
            "websiteId": WEBSITE_ID,
            "hostname": "site.test",
            "address": "127.0.0.1",
            "port": 39321,
        }
        facts = {
            "first": {"adapter": "goatcounter", "statePath": str(first.relative_to(self.root)), "settings": self.config},
            "second": {"adapter": "umami", "statePath": str(second.relative_to(self.root)), "settings": umami_config},
        }
        cfg = self.root / "logrotate.conf"
        cfg.write_text(
            f'"{self.log}" {{\n daily\n maxsize 1\n rotate -1\n nocompress\n'
            ' dateext\n dateformat .%Y%m%d%H%M%S\n missingok\n notifempty\n create 0640\n}\n'
        )
        reopen = self.root / "reopen"
        settings = {
            "logs": {"page-fixture": {"path": str(self.log), "durable": True, "rotateConfig": str(cfg)}},
            "consumers": facts,
            "logrotate": shutil.which("logrotate"),
            "reopen": [reader.sys.executable, "-c", "from pathlib import Path; Path(__import__('sys').argv[1]).touch()", str(reopen)],
            "reclaim": [],
            "maxBytes": 1,
            "retainSeconds": 7 * 86400,
        }
        sent = []
        def consume(directory):
            if directory == first:
                with patch.object(importer, "deliver", lambda config, hits, key: sent.extend(hits)):
                    importer.run(self.config, directory, self.key)
            else:
                with patch.object(umami, "deliver", lambda config, hits: sent.extend(hits)):
                    umami.run(umami_config, directory)
            self.assertEqual(maintenance.health(
                facts["first" if directory == first else "second"], self.root,
            )["state_valid"], 1)
        def maintain():
            with contextlib.redirect_stderr(io.StringIO()):
                return maintenance.maintain(settings, maintenance_state, self.root)
        consume(first)
        consume(second)
        # An actual open writer survives the rename; no cursor equality
        # can establish that the writer has closed.
        with self.log.open("ab") as writer:
            ok, metrics = maintain()
            self.assertFalse(ok)
            rotations = list(self.root.glob("access.jsonl.*"))
            self.assertEqual(len(rotations), 1)
            rotated = rotations[0]
            self.assertTrue(reopen.exists())
            self.assertIn('website_log_writer_busy{source="page-fixture"} 1', maintenance.metric_lines(metrics))
            writer.write(record("/late/"))
            writer.flush()
            consume(first)
            consume(second)
            ok, metrics = maintain()
            self.assertFalse(ok)
            self.assertTrue(rotated.exists())
            writer.write(record("/last/"))
            writer.flush()
        consume(first)
        ok, metrics = maintain()
        self.assertFalse(ok)
        self.assertTrue(rotated.exists())
        self.assertIn(f'website_analytics_import_lag_bytes{{consumer="second"}} {len(record("/last/"))}', maintenance.metric_lines(metrics))
        consume(second)
        # An importer currently running holds its exclusive lock.
        with (second / "lock").open("rb") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            ok, _ = maintain()
            self.assertFalse(ok)
            self.assertTrue(rotated.exists())
        ok, metrics = maintain()
        self.assertTrue(ok)
        self.assertFalse(rotated.exists())
        self.assertIn('website_log_budget_exceeded{source="page-fixture"} 0', maintenance.metric_lines(metrics))
        consume(first)
        consume(second)
        self.assertEqual([hit["path"] for hit in sent].count("/last/"), 2)
        self.assertEqual([hit["path"] for hit in sent].count("/late/"), 2)
        metrics_path = self.root / "metrics.prom"
        maintenance.write_metrics(metrics_path, ok, metrics)
        self.assertIn("website_log_maintenance_ok 1", metrics_path.read_text())
        self.assertNotIn(str(self.log), metrics_path.read_text())

        # Additional jobs can share a textfile directory, even when their
        # source and consumer names coincide.
        named_path = self.root / "preview.prom"
        maintenance.write_metrics(named_path, ok, metrics, "preview")
        self.assertTrue(all('maintenance="preview"' in line for line in named_path.read_text().splitlines()))
        def series(path):
            return {line.rsplit(" ", 1)[0] for line in path.read_text().splitlines()}
        self.assertTrue(series(metrics_path).isdisjoint(series(named_path)))

    def test_rotation_fault_stays_in_its_own_family(self):
        bad = self.root / "other.jsonl"
        bad.touch()
        bad.with_suffix(".jsonl.1.gz").touch()
        conf = self.root / "healthy.conf"
        conf.write_text(f'"{self.log}" {{\n size 1\n rotate -1\n create 0640\n}}\n')
        rotations = self.root / "signals"
        settings = {
            "logs": {
                "bad": {"path": str(bad), "durable": False, "rotateConfig": "unused"},
                "good": {"path": str(self.log), "durable": False, "rotateConfig": str(conf)},
            },
            "consumers": {}, "logrotate": shutil.which("logrotate"),
            "reopen": ["touch", str(rotations)], "reclaim": [], "maxBytes": 1, "retainSeconds": 86400,
        }
        with contextlib.redirect_stderr(io.StringIO()):
            ok, metrics = maintenance.maintain(settings, self.root / "maintenance", self.root)
        self.assertFalse(ok)
        metrics = list(maintenance.metric_lines(metrics))
        self.assertIn('website_log_rotation_ok{source="bad"} 0', metrics)
        self.assertIn('website_log_rotation_ok{source="good"} 1', metrics)
        self.assertTrue(bad.with_suffix(".jsonl.1.gz").exists())
        self.assertEqual(self.log.stat().st_size, 0)
        self.assertFalse(self.log.with_suffix(".jsonl.1").exists())
        self.assertTrue(rotations.exists())

    def test_maintenance_budget_prioritizes_reopen_and_resumes(self):
        paths = {name: self.root / f"{name}.jsonl" for name in ("a", "b")}
        for path in paths.values():
            path.touch()
            for suffix in (".1", ".2"):
                path.with_suffix(".jsonl" + suffix).write_bytes(b"fixture")
        settings = {
            "logs": {name: {"path": str(path), "durable": True, "rotateConfig": name}
                     for name, path in paths.items()},
            "consumers": {"reader": {"settings": {"logFile": str(paths["a"])}}},
            "logrotate": "rotate", "reopen": ["reopen"], "reclaim": [],
            "maxBytes": 1024, "retainSeconds": 86400,
        }
        clock = [0]
        calls = []
        rotate_results = iter([False, True, True])

        def command(argv, *, deadline=None):
            calls.append((argv[0], argv[-1]))
            self.assertGreater(deadline, clock[0])
            if argv[0] == "rotate":
                clock[0] = deadline
                return next(rotate_results)
            return True

        def inspect(path, *args, deadline=None):
            calls.append(("retire", path.name))
            self.assertGreater(deadline, clock[0])
            clock[0] = deadline
            return False, False, False

        def health(*args, deadline=None):
            calls.append(("health", "reader"))
            self.assertGreater(deadline, clock[0])
            return {"state_valid": 1}

        with patch.object(maintenance.time, "monotonic", lambda: clock[0]), \
             patch.object(maintenance, "run_command", command), \
             patch.object(maintenance, "inspect_rotation", inspect), \
             patch.object(maintenance, "health", health), \
             contextlib.redirect_stderr(io.StringIO()):
            # Unknown, failed-but-deferred, then recovered rotation outcomes.
            for name, suffix, reopen, outcomes in (
                ("a", ".1", True, {"a": False}),
                ("b", ".1", True, {"a": False, "b": True}),
                ("a", ".2", False, {"a": True, "b": True}),
            ):
                calls.clear()
                ok, metrics = maintenance.maintain(settings, self.root / "maintenance", self.root)
                metrics = list(maintenance.metric_lines(metrics))
                self.assertEqual(ok, all(outcomes.values()))
                self.assertEqual(
                    {m for m in metrics if m.startswith("website_log_rotation_ok{")},
                    {f'website_log_rotation_ok{{source="{n}"}} {int(v)}' for n, v in outcomes.items()},
                )
                expected = [("rotate", name)]
                if reopen:
                    expected.append(("reopen", "reopen"))
                expected += [("retire", paths[name].name + suffix), ("health", "reader")]
                self.assertEqual(calls, expected)
                self.assertIn('website_log_maintenance_deferred{phase="rotate"} 1', metrics)
                self.assertIn('website_log_maintenance_deferred{phase="retire"} 2', metrics)
                self.assertIn('website_log_maintenance_deferred{phase="health"} 0', metrics)
                self.assertIn('website_analytics_import_state_valid{consumer="reader"} 1', metrics)

    def test_retention_pending_and_log_only_preserve_rotations(self):
        directory = self.root / "abird/goatcounter/first"
        reader.run(self.config, directory, self.config, lambda _: None)
        rotated = self.log.with_suffix(".jsonl.1")
        self.log.rename(rotated)
        self.log.touch()
        reader.run(self.config, directory, self.config, lambda _: None)
        active = reader.file_identity(self.log.stat())
        facts = [{"adapter": "goatcounter", "statePath": str(directory.relative_to(self.root)), "settings": self.config}]
        state_path = directory / "state.json"
        state = json.loads(state_path.read_text())
        state["pending"] = {"fixture": "ambiguous"}
        reader.save(state_path, state)
        self.assertEqual(maintenance.inspect_rotation(rotated, active, facts, True, self.root, [], True), (False, False, False))
        self.assertTrue(rotated.exists())
        del state["pending"]
        reader.save(state_path, state)
        self.assertEqual(maintenance.inspect_rotation(rotated, active, facts, True, self.root, [], True), (False, False, False))
        self.assertTrue(rotated.exists())
        # A manual log-only source has no acknowledgement authority.
        self.assertEqual(maintenance.inspect_rotation(rotated, active, [], True, self.root, [], True), (False, False, False))
        self.assertTrue(rotated.exists())
        # Best-effort operational logs have an explicit finite policy.
        self.assertEqual(maintenance.inspect_rotation(rotated, active, [], False, self.root, [], True), (True, False, False))
        self.assertFalse(rotated.exists())

    def test_compressed_rotation_is_not_silently_skipped(self):
        self.log.with_suffix(".jsonl.1.gz").write_bytes(b"compressed")
        with self.assertRaisesRegex(reader.ImportFailure, "compressed"):
            self.run_import()


if __name__ == "__main__":
    unittest.main()
