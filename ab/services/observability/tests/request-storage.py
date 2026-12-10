"""Isolated nginx timing sample -> Vector/mTLS hub -> stored histogram."""
import json
import math
import socket
import subprocess
import sys
import time
from contextlib import ExitStack
from pathlib import Path
from urllib.error import URLError
from urllib.parse import urlencode
from urllib.request import urlopen


def port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def run(stack, config):
    processes = []

    def start(*argv):
        proc = subprocess.Popen(argv)
        processes.append(proc)

        def stop():
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        stack.callback(stop)

    def vector(name, settings):
        Path(name).mkdir()
        settings["data_dir"] = str(Path(name).resolve())
        path = Path(name + ".json")
        path.write_text(json.dumps(settings))
        start("vector", "--config-json", str(path))

    def eventually(check):
        end = time.monotonic() + 40
        while True:
            assert all(p.poll() is None for p in processes), "fixture process exited"
            try:
                return check()
            except (AssertionError, URLError):
                if time.monotonic() >= end:
                    raise
                time.sleep(.25)

    base = f"http://127.0.0.1:{port()}"
    start("victoria-metrics", "-httpListenAddr=" + base.split("//")[1],
          "-storageDataPath=vm", "-memory.allowedBytes=128MiB",
          "-search.latencyOffset=0s", "-inmemoryDataFlushInterval=1s")
    eventually(lambda: urlopen(base + "/health", timeout=2).close())

    address = f"127.0.0.1:{port()}"
    hub = config["hub"]
    source = hub["sources"]["metrics_src"] | {"address": address}
    sink = hub["sinks"]["victoriametrics"] | {"endpoint": base + "/api/v1/write"}
    vector("hub", hub | {"sources": {"metrics_src": source}, "sinks": {"vm": sink}})

    log = Path("requests.jsonl").resolve()
    log.touch()
    agent = config["agent"]
    # Use the rendered agent, replacing only fixture endpoints and timings.
    del agent["sources"]["journal"], agent["transforms"]["journal_remap"]
    probe_port = port()
    start("blackbox_exporter", f"--web.listen-address=127.0.0.1:{probe_port}",
          "--config.file=" + config["blackboxConfig"])
    for name in ("available", "missing"):
        scrape = agent["sources"]["scrape_probe_" + name]
        endpoint, = scrape["endpoints"]
        scrape.update(endpoints=[endpoint.replace(":9115/", f":{probe_port}/")
                                 .replace("%3A19001", "%3A" + base.rsplit(":", 1)[1])],
                      scrape_interval_secs=1)
    agent["sources"]["nginx_requests"].update(include=[str(log), str(log) + ".*"], glob_minimum_cooldown_ms=250)
    agent["transforms"]["nginx_request_rollup"]["interval_ms"] = 500
    agent["sinks"]["hub_metrics"]["address"] = "https://" + address
    agent["sinks"]["hub_logs"] = {"type": "blackhole", "inputs": ["nginx_request_log"]}
    vector("agent", agent)

    def query(expr):
        with urlopen(base + "/api/v1/query?" + urlencode({"query": expr}), timeout=3) as result:
            return json.load(result)["data"]["result"]

    def measure(metric, expected):
        rows = query("website_http_" + metric)
        actual = {r["metric"]["status_class"]: float(r["value"][1]) for r in rows}
        assert len(rows) == len(expected) and actual.keys() == expected.keys(), (metric, actual)
        assert all(math.isclose(value, actual[key]) for key, value in expected.items()), (metric, actual)
        for r in rows:
            labels = r["metric"]
            assert labels["boundary"] == "origin" and labels["site"] == "site.test" and labels["route"] == "/api/test"
            assert labels["method"] == "GET"
            assert set(labels) <= {"__name__", "host", "instance", "job", "site", "route", "method", "status_class", "le", "boundary"}

    def row(duration, status="2xx", upstream="-"):
        return json.dumps(dict(site="site.test", route="/api/test", status_class=status, method="GET",
                               duration=duration, upstream=upstream)) + "\n"

    log.write_text(row("0.002") + row("0.022", upstream="0.010, 0.005") + row("0.25", "5xx"))
    eventually(lambda: measure("request_duration_seconds_count", {"2xx": 2, "5xx": 1}))
    eventually(lambda: measure("upstream_duration_seconds_sum", {"2xx": .015}))
    measure("request_duration_seconds_sum", {"2xx": .024, "5xx": .25})
    measure('request_duration_seconds_bucket{le="0.025"}', {"2xx": 2, "5xx": 0})
    log.rename(str(log) + ".1")
    log.write_text(row("0.100"))
    eventually(lambda: measure("request_duration_seconds_count", {"2xx": 3, "5xx": 1}))
    def probes():
        rows = query('probe_success{job="http-probe",host="fixture"}')
        results = {r["metric"].get("probe"): float(r["value"][1]) for r in rows}
        assert results == {"available": 1, "missing": 0}, results

    eventually(probes)
    for panel in config["dashboard"]["panels"]:
        for target in panel["targets"]:
            query(target["expr"].replace("$__rate_interval", "5m").replace("$boundary", "origin")
                  .replace("$site", "site.test").replace("$route", ".*"))
    print("Passed: stored counts, sums, buckets, upstream retries, rotation, named probe success/failure, and dashboard queries")


with ExitStack() as stack:
    run(stack, json.loads(Path(sys.argv[1]).read_text()))
