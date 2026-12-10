#!/usr/bin/env python3
"""Umami batch delivery adapter for the shared nginx page-log reader."""

import datetime
import json
import re
import sys
import uuid

import log_reader


def deliver(config, hits):
    # /api/batch supports per-event visitor IP, user agent and original time.
    events = [
        {
            "type": "event",
            "payload": {
                "website": config["websiteId"],
                "hostname": config["hostname"],
                "url": hit["path"],
                "referrer": hit["referrer"],
                "timestamp": int(datetime.datetime.fromisoformat(
                    hit["time"].replace("Z", "+00:00")
                ).timestamp()),
                "userAgent": hit["user_agent"],
            }
            | ({"ip": hit["ip"]} if not hit.get("delayed") else {})
            | ({"screen": str(hit["width"])} if "width" in hit else {})
            | ({"language": hit["language"]} if hit.get("language") else {}),
        }
        for hit in hits
    ]
    response = log_reader.post_json(
        config, "/api/batch", events,
        {"User-Agent": "Mozilla/5.0 (compatible; Abird page-log importer)"},
        200,
    )
    try:
        result = json.loads(response)
        # 3.5.0 counts bot-filtered events as processed, not necessarily stored.
        # Its optional cache is not a receipt for the batch; never retain it.
        if (
            all(type(result[k]) is int for k in ("size", "processed", "errors"))
            and result["size"] == result["processed"] == len(events)
            and result["errors"] == 0
            and result["details"] == []
        ):
            return
    except (ValueError, TypeError, KeyError):
        pass
    # Partial success cannot safely be retried as a whole.
    raise log_reader.ImportFailure("collector batch not fully accepted; delivery unresolved")


def run(config, state_dir, key_file=None, resolve=None):
    identity = log_reader.cursor_source("umami", config)
    log_reader.run(config, state_dir, identity, lambda hits: deliver(config, hits), resolve, batch_size=100)


def validate(config):
    if str(uuid.UUID(config["websiteId"])) != config["websiteId"]:
        raise log_reader.ImportFailure("invalid collector website ID")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.-]*", config["hostname"]):
        raise log_reader.ImportFailure("invalid website hostname")


if __name__ == "__main__":
    sys.exit(log_reader.cli(run, validate))
