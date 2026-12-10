"""Exercise generated nginx locations against a real HTTP authorization boundary."""
import http.client
import json
import os
from pathlib import Path
import shutil
import socket
import signal
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs
from log_reader import file_identity, run as import_page_log
from maintenance import create_active, inspect_rotation


class Auth(BaseHTTPRequestHandler):
    calls = []

    def log_message(self, *args):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.calls.append((self.path, dict(self.headers)))
        self.send_response(201 if self.path in {"/api/early-access", "/api/public"} and body.rstrip() == b"fixture" else 400)
        self.send_header("Cache-Control", "public, max-age=600")
        self.send_header("Surrogate-Control", "max-age=600")
        self.end_headers()

    def do_GET(self):
        self.calls.append((self.path, dict(self.headers)))
        cookie = self.headers.get("Cookie", "")
        if self.path == "/internal/authorize":
            if self.headers.get("X-Uauth-Proxy-Key") != "fixture-only":
                status = 403
            elif cookie == "session=approved" or "__Host-uauth.session=fixture-session" in cookie.split("; "):
                status = 204
            else:
                status = 401
        elif self.path == "/oauth2/sign_in":
            status = 302
        elif self.path.startswith("/oauth2/auth"):
            groups = parse_qs(urlsplit(self.path).query).get("allowed_groups")
            if cookie == "session=outage":
                status = 503
            elif cookie == "session=forbidden" or (groups and cookie != "session=engineering"):
                status = 403 if cookie else 401
            else:
                status = 202 if cookie == "session=approved" else 401
            if cookie == "session=engineering":
                status = 202
        elif self.path == "/reports/next":
            status = 302
        else:
            status = 200
        self.send_response(status)
        if self.path == "/reports/next":
            self.send_header("Location", "/reports/today")
            self.send_header("Set-Cookie", "view=compact; Path=/reports/")
        self.send_header("Content-Type", "application/json" if self.path == "/reports" else "text/html")
        if self.path == "/oauth2/sign_in":
            self.send_header("Location", "https://idp.test/authorize")
        if self.path == "/upstream-redirect":
            self.send_header("X-Accel-Redirect", "/index.html")
        if self.path.startswith("/oauth2/auth") and status == 202:
            self.send_header("X-Auth-Request-User", "fixture-user")
            self.send_header("X-Auth-Request-Groups", "engineering")
        elif status == 200:
            self.send_header("Cache-Control", "public, max-age=600")
        self.end_headers()
        self.wfile.write(b'<a href="/reports/today">Today</a>' if self.path == "/reports/today" else b"auth fixture")


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def main():
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        site = root / "site"
        site.mkdir()
        (site / "index.html").write_text("private static page")
        (site / "404.html").write_text("custom missing document")
        (site / "app.js").write_text("private asset")
        (site / "guide.pdf").write_bytes(b"private download")
        (site / "docs").mkdir()
        (site / "docs/index.html").write_text("private docs")
        (site / "api").mkdir()
        (site / "api/hidden.html").write_text("not an eligible page")
        (site / "api/index.html").write_text("not an eligible directory")
        compose = Path(sys.argv[2])
        shutil.copytree(compose / "conf.d/lib", root / "security")
        for security in (root / "security").glob("*.conf"):
            security.chmod(0o600)
            security.write_text(security.read_text().replace(
                "/etc/nginx/conf.d/lib", str(root / "security")))
        include = root / "nginx-proxy.conf"
        include.write_text('set $uauth_proxy_key "fixture-only";\n')
        auth = ThreadingHTTPServer(("127.0.0.1", 0), Auth)
        thread = threading.Thread(target=auth.serve_forever, daemon=True)
        thread.start()
        port = free_port()
        log = root / "analytics.jsonl"
        spa_log = root / "spa-analytics.jsonl"
        timing_log = root / "timing-analytics.jsonl"
        groups_log = root / "groups-analytics.jsonl"
        config = Path(sys.argv[1]).read_text()
        config = config.replace("18418", str(auth.server_port)).replace("18419", str(port))
        config = config.replace("SITE_ROOT", str(site))
        config = config.replace("/tmp/static-analytics.jsonl", str(log))
        pause = log.with_name("." + log.name + ".telemetry-paused")
        config = config.replace("/tmp/.static-analytics.jsonl.telemetry-paused", str(pause))
        config = config.replace("/tmp/spa-analytics.jsonl", str(spa_log))
        config = config.replace("/tmp/timing-analytics.jsonl", str(timing_log))
        config = config.replace("/tmp/groups-analytics.jsonl", str(groups_log))
        telemetry = root / "request-telemetry.jsonl"
        config = config.replace("/var/log/nginx/request-telemetry.jsonl", str(telemetry))
        config = config.replace("/var/log/nginx/access.log", str(root / "access.log"))
        config = config.replace("/run/uauth-test", str(root))
        config = config.replace("/run/uauth-missing", str(root / "missing-credential"))
        config = config.replace("/etc/nginx/conf.d/lib", str(root / "security"))
        base = (compose / "nginx.conf").read_text()
        maps = base.split("    # ---------- proxy headers ----------")[1].split("    proxy_http_version")[0]
        analytics = base.split("    # Page analytics")[1].split("    # log_not_found")[0]
        analytics = "\n".join(analytics.splitlines()[1:])
        preamble = (
            f"daemon off;\npid {root}/nginx.pid;\nerror_log {root}/error.log;\n"
            "events {}\nhttp {\n"
            "types { text/html html; application/javascript js; application/pdf pdf; }\n"
            f"log_format main '$server_name $request';\naccess_log off;\nclient_body_temp_path {root}/body;\n"
            f"proxy_temp_path {root}/proxy;\n"
            + maps + analytics
        )
        conf = root / "nginx.conf"
        composed = Path(sys.argv[4]).read_text().replace("/etc/nginx/conf.d/lib", str(root / "security"))
        composed = composed.replace("/tmp/static-analytics.jsonl", str(log))
        composed = composed.replace("listen 80;", f"listen 127.0.0.1:{port};")
        conf.write_text(preamble + composed + "\n}\n")
        nginx = ["nginx", "-p", str(root), "-c", str(conf)]
        subprocess.run([*nginx, "-t", "-e", "stderr"], check=True)
        # Both endpoints charge the same address, not a fresh allowance per vhost.
        for suffix, key, rate, burst in [
            ("", "$binary_remote_addr", "2r/s", 12),
            ("_prefix", "$client_addr_prefix_key", "10r/s", 60),
            ("_minute", "$binary_remote_addr", "60r/m", 30),
            ("_minute_prefix", "$client_addr_prefix_key", "300r/m", 150),
        ]:
            zone = "browser_telemetry_rate_limit" + suffix
            assert composed.count(f"limit_req_zone {key} zone={zone}:10m rate={rate};") == 1, zone
            assert composed.count(f"limit_req zone={zone} burst={burst} nodelay;") == 2, zone
        conf.write_text(preamble + config + "\n}\n")
        proc = subprocess.Popen([*nginx, "-e", str(root / "error.log")])
        count = 0

        def get(host, path="/", cookie=None, browser=False, extra=None, body=None):
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            headers = {"Host": host}
            if cookie:
                headers["Cookie"] = "session=" + cookie
            if browser:
                headers["Accept"] = "text/html"
            headers.update(extra or {})
            conn.request("GET" if body is None else "POST", path, body=body, headers=headers)
            response = conn.getresponse()
            cache = response.headers.get_all("Cache-Control") or []
            if "private, no-store" in cache:
                assert cache == ["private, no-store"], cache
                assert response.headers.get("Surrogate-Control") is None
            result = response.status, dict(response.getheaders()), response.read()
            conn.close()
            return result

        def check(host, path, status, **kwargs):
            nonlocal count
            result = get(host, path, **kwargs)
            assert result[0] == status, (host, path, result)
            count += 1
            return result

        try:
            for _ in range(100):
                if proc.poll() is not None:
                    raise RuntimeError((root / "error.log").read_text())
                try:
                    get("public.test")
                    break
                except OSError:
                    time.sleep(.025)
            # Existing proxy declarations retain the browser-facing OAuth2
            # redirect and their upstream cache policy without a public origin.
            login = check("ingress.test", "/reports?x=1", 302, browser=True)
            assert login[1]["Location"] == "https://ingress.test/oauth2/sign_in?rd=https://ingress.test/reports?x=1"
            resource = check("ingress.test", "/reports", 200, cookie="approved")
            assert resource[1]["Cache-Control"] != "private, no-store"
            # Ordinary static roots retain native nginx directory redirects.
            assert check("static.test", "/docs", 301)[1]["Location"] == f"http://static.test:{port}/docs/"
            # An existing SPA can own API-style client routes and mounted
            # asset fallbacks until its owner selects a reserved path policy.
            assert check("static.test", "/api/client-route", 200)[2] == b"private static page"
            assert check("static.test", "/mounted/missing.js", 200)[2] == b"private static page"
            # First vhost is the fallback; unknown hosts must not create its samples.
            check("not-enrolled.test", "/", 200)
            check("a-metrics.test", "/app.js?secret=metrics-only", 200)
            check("timing-alias.test", "/missing.js", 404)
            check("public.test", "/", 200)
            check("public-alias.test", "/?token=alias-fixture", 200)
            check("quiet.test", "/?token=quiet-fixture", 200)
            check("proxy.test", "/api/example?fixture=1", 200)
            for path in ["/missing", "/missing.html"]:
                assert check("public.test", path, 404)[2] == b"custom missing document"
            for path in ["/missing.js", "/api/missing"]:
                assert check("public.test", path, 404)[2] != b"custom missing document"
            check("public.test", "/api/early-access", 401, body=b"fixture")
            check("public.test", "/api/early-access", 403, cookie="approved", body=b"fixture")
            spoof = {"X-Auth-Request-User": "untrusted", "X-Forwarded-Groups": "untrusted"}
            result = check("public.test", "/api/early-access", 201, cookie="engineering", body=b"fixture", extra=spoof)
            assert result[1]["Cache-Control"] == "private, no-store"
            assert Auth.calls[-1][1]["X-Auth-Request-User"] == "fixture-user"
            assert Auth.calls[-1][1]["X-Forwarded-Groups"] == "engineering"
            result = check("public.test", "/reports", 200, cookie="engineering", extra=spoof)
            assert result[1]["Cache-Control"] == "private, no-store"
            assert not any(name.lower() in {key.lower() for key in Auth.calls[-1][1]} for name in spoof)
            redirected = check("public.test", "/reports/next", 302, cookie="engineering")
            assert redirected[1]["Location"] == "/reports/today"
            assert redirected[1]["Set-Cookie"] == "view=compact; Path=/reports/"
            page = check("public.test", "/reports/today", 200, cookie="engineering",
                         extra={"X-Forwarded-Prefix": "/other"})
            assert page[2] == b'<a href="/reports/today">Today</a>'
            assert Auth.calls[-1][0] == "/reports/today" and "X-Forwarded-Prefix" not in Auth.calls[-1][1]
            check("public.test", "/api/public", 200, extra=spoof)
            assert not any(name.lower() in {key.lower() for key in Auth.calls[-1][1]} for name in spoof)
            check("public.test", "/api/early-access", 500, cookie="outage", body=b"fixture")
            assert check("public.test", "/old?x=1", 308)[1]["Location"] == "/new/?x=1"
            assert check("public.test", "/docs?x=1", 301)[1]["Location"] == "/docs/?x=1"
            check("private.test", "/", 401)
            target = "/deep/link?view=monthly&page=2&mark=a%2Bb&rd=app-value"
            for host, public_port in [("private.test", None), ("groups.test", "8443"), ("groups-alias.test", "8443")]:
                authority = f"{host}:{public_port}" if public_port else host
                # The outer proxy preserves the vhost but may strip its port.
                redirect = check(host, target, 302, browser=True, extra={
                    "X-Forwarded-Host": "internal.test", "X-Forwarded-Proto": "http",
                    "X-Forwarded-Port": "8080", "X-Auth-Request-Redirect": "/unrelated",
                })
                assert redirect[1]["Location"] == "https://idp.test/authorize"
                assert redirect[1]["Cache-Control"] == "private, no-store"
                path, headers = Auth.calls[-1]
                assert path == "/oauth2/sign_in"  # No application args parsed as gateway options.
                assert headers["X-Auth-Request-Redirect"] == f"https://{authority}{target}"
                assert headers["X-Forwarded-Uri"] == target
                callback = "/oauth2/callback?code=fixture"
                check(authority, callback, 200)
                assert Auth.calls[-1][0] == callback
                for h in (headers, Auth.calls[-1][1]):
                    assert h["Host"] == h["X-Forwarded-Host"] == authority
                    assert h["X-Forwarded-Proto"] == "https" and h["X-Forwarded-Port"] == (public_port or "443")
            for path in ["/", "/app.js", "/guide.pdf", "/deep/link", "/docs/"]:
                result = check("private.test", path, 200, cookie="approved")
                assert "no-store" in result[1]["Cache-Control"]
                assert result[1]["X-Content-Type-Options"] == "nosniff"
                assert "Content-Security-Policy" in result[1]
                check("private.test", path, 401)
                check("private.test", path, 403, cookie="forbidden")
            check("private.test", "/missing.js", 404, cookie="approved")
            for path in ["/api/unknown", "/%61pi/unknown", "/auth/unknown", "/internal/unknown"]:
                check("private.test", path, 404, cookie="approved")
            check("private.test", "/", 500, cookie="outage")
            check("private.test", "/oauth2/auth", 404)
            check("private.test", "/oauth2/callback?code=secret", 200)
            check("private.test", "/oauth2/static/login.css", 200)
            check("groups.test", "/", 403, cookie="approved")
            check("groups.test", "/missing", 401)
            missing = check("groups.test", "/missing", 404, cookie="engineering")
            assert missing[2] == b"custom missing document" and missing[1]["Cache-Control"] == "private, no-store"
            check("groups.test", "/?allowed_groups=anything", 200, cookie="engineering")
            assert any("allowed_groups=engineering" in path for path, _ in Auth.calls)
            check("mounted.test", "/docs/", 401)
            check("mounted.test", "/docs/app.js", 200, cookie="approved")
            check("mounted.test", "/docs/deep/link", 200, cookie="approved")
            check("mounted.test", "/docs/missing.js", 404, cookie="approved")
            check("mounted.test", "/docs/app.js", 401)
            assert check("product-alias.test", "/guide.pdf?x=1", 308)[1]["Location"] == "https://product.test/guide.pdf?x=1"
            before = len(Auth.calls)
            check("product-alias.test", "/api/early-access", 421, body=b"fixture")
            assert len(Auth.calls) == before
            check("product.test", "/", 401)
            check("product.test", "/api/early-access", 401, body=b"fixture")
            signup = check("product.test", "/api/early-access", 201, cookie="approved", body=b"fixture", extra=spoof)
            assert "no-store" in signup[1]["Cache-Control"]
            upload = b"fixture".ljust(1024 * 1024 + 1)
            check("public.test", "/api/early-access", 201, cookie="engineering", body=upload)
            check("product.test", "/api/early-access", 201, cookie="approved", body=upload)
            check("public.test", "/api/public", 201, body=upload)
            check("product.test", "/api/early-access", 413, cookie="approved", body=upload.ljust(2 * 1024 * 1024 + 1))
            key = "__Host-uauth.session=fixture-session"
            flow = "__Secure-uauth.flow=fixture-flow"
            for cookies, expected in [
                (key, None), (f"{key}; a=1", "a=1"), (f"a=1; {key}", "a=1"),
                (f"a=1; {key}; {flow}; b=2", "a=1; b=2"), ("a=1; b=2", "a=1; b=2"),
                (f"{key}; {key}; a=1", None),
            ]:
                check("public.test", "/api/public", 200, extra={"Cookie": cookies})
                assert Auth.calls[-1][1].get("Cookie") == expected
            cookies = f"{key}; cart=two"
            check("product.test", "/api/early-access", 201, body=b"fixture", extra={"Cookie": cookies})
            assert Auth.calls[-2][0] == "/internal/authorize" and Auth.calls[-2][1]["Cookie"] == cookies
            assert Auth.calls[-1][1].get("Cookie") == "cart=two"
            assert not any(name.lower() in {key.lower() for key in Auth.calls[-1][1]} for name in spoof)
            check("product.test", "/app.js", 200, cookie="approved",
                  extra={"X-Uauth-Proxy-Key": "attacker"})
            login = check("product.test", "/auth/login", 200)
            assert login[1]["X-Content-Type-Options"] == "nosniff"
            assert "no-store" in login[1]["Cache-Control"]
            check("product.test", "/api/auth/get-session", 200)
            check("product.test", "/_uauth/authorize-approved", 404)
            login = check("product.test", "/guide.pdf?x=1&y=2", 302, browser=True)
            assert login[1]["Location"] == "/auth/login?rd=/guide.pdf?x=1&y=2"
            assert login[1]["X-Content-Type-Options"] == "nosniff"
            check("missing-credential.test", "/app.js", 403, cookie="approved",
                  extra={"X-Uauth-Proxy-Key": "fixture-only"})
            check("public.test", "/app.js", 200)
            check("mounted.test", "/team/", 401)
            check("mounted.test", "/team/", 403, cookie="approved")
            check("mounted.test", "/team/app.js", 200, cookie="engineering")
            check("mounted.test", "/team-alias/app.js", 200, cookie="engineering")
            check("public.test", "/?token=do-not-log", 200,
                  extra={"Referer": "https://example.org/path?token=hidden",
                         "Accept-Language": "en-SG,en;q=0.9,ko;q=0.8"})
            check("public.test", "/app.js", 200)
            check("public.test", "/upstream-page", 200)
            check("public.test", "/upstream-redirect", 200)
            for path in ["/%61pi/hidden.html", "/a/../api/hidden.html", "/%61pi/"]:
                check("public.test", path, 200)
            check("public.test", "/docs/", 200, extra={"Accept-Language": "ko-KR;q=1,en;q=0.9"})
            check("public.test", "/docs/", 200, extra={"Accept-Language": "en;q=0"})
            # Raw URI is retained through an index or SPA internal redirect.
            check("private.test", "//", 200, cookie="approved")
            check("private.test", "/client/route?token=do-not-log", 200, cookie="approved",
                  extra={"Accept-Language": "fr-FR,fr;q=0.8"})
            check("private.test", "/%61pi/unknown", 404, cookie="approved")
            entries = [json.loads(line) for line in log.read_text().splitlines()]
            assert entries and {row["path"] for row in entries} == {"/"}
            assert all("token" not in json.dumps(row) for row in entries)
            assert any(row["referrer"] == "https://example.org" and row["language"] == "en" for row in entries)
            # Browser-owned routes suppress document counting, including aliases
            # of the directory index. The same log receives accepted batches.
            endpoint = "/_telemetry/pageviews"
            header = {"Origin": "https://public.test", "Accept-Language": "ko-KR",
                      "X-Telemetry-Batch": '[["/docs",1796800000,"https://example.org",390],["/docs",1796800001,1920],["/docs",1796800002]]'}
            check("public.test", endpoint, 204, body=b"", extra=header)
            check("public.test", endpoint, 403, body=b"", extra=header | {"Origin":"https://other.test"})
            check("public.test", endpoint, 400, body=b"", extra=header | {"X-Telemetry-Batch":'[["/unknown",1796800000]]'})
            for width in ("0", "-390", "1.5", "123456", '"model-name"'):
                check("public.test", endpoint, 400, body=b"", extra=header | {
                    "X-Telemetry-Batch": '[["/docs",1796800000,' + width + ']]'})
            check("public.test", endpoint, 400, body=b"x", extra=header)
            check("public.test", endpoint, 405, extra=header)
            accepted = [json.loads(line) for line in log.read_text().splitlines()]
            batches = [row for row in accepted if row.get("kind") == "pageview.batch"]
            assert len(batches) == 1 and batches[0]["language"] == "ko", batches
            assert batches[0]["batch"] == header["X-Telemetry-Batch"]
            statuses = [get("public.test", endpoint, extra=header, body=b"")[0] for _ in range(20)]
            assert 429 in statuses and set(statuses) <= {204, 429}, statuses
            # The independent telemetry allowance never consumes page capacity.
            check("public.test", "/", 200)
            accepted = [json.loads(line) for line in log.read_text().splitlines()]
            assert sum(row.get("kind") == "pageview.batch" for row in accepted) == 1 + statuses.count(204)
            before = log.stat().st_size
            pause.touch()
            check("public.test", endpoint, 503, body=b"", extra=header)
            check("public.test", "/", 200)
            assert log.stat().st_size == before
            pause.unlink()
            check("public.test", "/", 200)
            assert log.stat().st_size > before
            assert not any("en-SG" in json.dumps(row) or "q=0.9" in json.dumps(row) for row in entries)
            group_entries = [json.loads(line) for line in groups_log.read_text().splitlines()]
            assert [row["path"] for row in group_entries] == ["/"], group_entries
            spa_entries = [json.loads(line) for line in spa_log.read_text().splitlines()]
            assert any(row["path"] == "/client/route" for row in spa_entries), spa_entries
            assert all(row["language"] == "" for row in spa_entries)
            assert all("token" not in json.dumps(row) and not row["path"].startswith("/%61pi") for row in spa_entries)
            # A real normalized root request with an unusual raw spelling
            # cannot block the following valid pageview.
            spa_hits = []
            spa_identity = {"logFile": str(spa_log), "fixture": "spa"}
            import_page_log(spa_identity, root / "spa-cursor", spa_identity, spa_hits.extend)
            assert all(hit["path"] != "//" for hit in spa_hits)
            assert spa_hits[-1]["path"] == "/client/route", spa_hits
            rows = [json.loads(line) for line in telemetry.read_text().splitlines()]
            assert timing_log.read_text() == "", "unknown fallback host was attributed a pageview"
            timing = [r for r in rows if "status_class" in r]
            assert [r["status_class"] for r in timing] == ["2xx", "4xx"], timing
            assert all(r["site"] == "a-metrics.test" and r["route"] == "static-asset" for r in timing)
            assert all(set(r) == {"site", "route", "method", "status_class", "duration", "upstream"} for r in timing)
            records = [r for r in rows if "status_class" not in r]
            assert not any(r["site"] == "a-metrics.test" for r in records)
            assert records and not any(r["vhost"] in {"groups.test", "quiet.test"} for r in records)
            assert any(r["site"] == "public.test" and r["vhost"] == "public-alias.test" for r in records)
            assert any(r["site"] == "proxy.test" and r["route"] == "/" for r in records)
            assert any(r["vhost"] == "private.test" and r["status"] == "302" for r in records)
            assert all(set(r) == {"time", "site", "vhost", "route", "method", "status", "duration",
                                 "upstream", "connect", "header", "bytes"} for r in records)
            assert "do-not-log" not in telemetry.read_text()
            assert "fixture-only" not in telemetry.read_text()
            raw = (root / "access.log").read_text()
            assert "proxy.test GET /api/example?fixture=1" in raw
            assert not any(host in raw for host in ["public.test", "public-alias.test", "quiet.test", "groups.test", "private.test"])
            assert "do-not-log" not in raw and "alias-fixture" not in raw
            assert any(r["route"] == "/api/early-access" and r["status"] == "201"
                       for r in records)
            assert any(r["route"] == "static-asset" and r["status"] == "404" for r in records)
            # Exercise the real Vector transforms against real nginx output.
            settings = json.loads(Path(sys.argv[3]).read_text())
            settings["data_dir"] = str(root / "vector")
            (root / "vector").mkdir()
            settings["sources"]["nginx_requests"]["include"] = [str(telemetry)]
            vector_config = root / "vector.json"
            vector_config.write_text(json.dumps(settings))
            subprocess.run(["vector", "validate", "--no-environment", str(vector_config)], check=True)
            # The file source is validated above. Finite stdin drains the identical
            # parse/histogram/rollup graph deterministically without sleep-based tests.
            settings["sources"]["nginx_requests"] = {"type": "stdin"}
            vector_config.write_text(json.dumps(settings))
            legacy = dict(records[0])
            legacy.pop("vhost")
            input_log = telemetry.read_text() + json.dumps(legacy) + "\n"
            run = subprocess.run(["vector", "--config-json", str(vector_config)],
                                 input=input_log, text=True, capture_output=True, timeout=30)
            assert run.returncode == 0, run.stderr
            output = [json.loads(line) for line in run.stdout.splitlines()]
            logs = [row for row in output if row.get("service") == "nginx"]
            metrics = [row for row in output if row.get("name") == "website_http_request_duration_seconds"]
            assert len(logs) == len(records) + 1, (len(logs), len(records), run.stderr)
            assert sum(row["aggregated_histogram"]["count"] for row in metrics) == len(rows) + 1, (output[-3:], run.stderr)
            assert all(row["tags"]["boundary"] == "origin" and "vhost" not in row["tags"] for row in metrics)
            assert not any(row["site"] == "a-metrics.test" for row in logs)
            assert {r["tags"]["status_class"] for r in metrics if r["tags"]["site"] == "a-metrics.test"} == {"2xx", "4xx"}
            assert all(r["tags"]["method"] == "GET" for r in metrics if r["tags"]["site"] == "a-metrics.test")
            assert any(row["site"] == "public.test" and row["vhost"] == "public-alias.test" for row in logs)
            assert any(row["site"] == legacy["site"] and row["vhost"] == legacy["site"] for row in logs)
            assert any(row.get("name") == "website_http_upstream_duration_seconds" for row in output)
            assert all(row["timestamp"] and row["duration_seconds"] >= 0 for row in logs)
            # Real nginx reopen, not merely a successful signal invocation.
            # Hold a writer lease guard until the old worker descriptors close.
            rotated = spa_log.with_suffix(".jsonl.fixture-rotation")
            spa_log.rename(rotated)
            create_active(spa_log)
            active = file_identity(spa_log.stat())
            facts = [{"statePath": "spa-cursor", "settings": spa_identity}]
            signal.signal(signal.SIGIO, lambda *_: None)
            assert inspect_rotation(rotated, active, facts, True, root, [], True) == (False, True, False)
            proc.send_signal(signal.SIGUSR1)
            deadline = time.monotonic() + 5
            while True:
                _, busy, failed = inspect_rotation(rotated, active, facts, True, root, [], False)
                assert not failed
                if not busy:
                    break
                assert time.monotonic() < deadline, "nginx did not close its rotated writer"
                time.sleep(.025)
            # Even after closure, the consumer must observe the new active inode.
            assert inspect_rotation(rotated, active, facts, True, root, [], True) == (False, False, False)
            check("private.test", "/after-reopen", 200, cookie="approved")
            assert json.loads(spa_log.read_text().splitlines()[-1])["path"] == "/after-reopen"
            import_page_log(spa_identity, root / "spa-cursor", spa_identity, spa_hits.extend)
            assert spa_hits[-1]["path"] == "/after-reopen"
            assert inspect_rotation(rotated, active, facts, True, root, [], True) == (True, False, False)
            import_page_log(spa_identity, root / "spa-cursor", spa_identity, spa_hits.extend)
            assert sum(hit["path"] == "/after-reopen" for hit in spa_hits) == 1
            print("nginx rename/reopen -> durable reader -> lease-safe retirement passed")
            print("nginx telemetry -> real Vector logs and histogram rollup passed")
            print(f"{count} nginx HTTP assertions passed; private files, auth failures and query-free logs")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            auth.shutdown()
        if proc.returncode not in [0, -15]:
            raise RuntimeError((root / "error.log").read_text())


if __name__ == "__main__":
    main()
