#!/usr/bin/env python3
"""GoatCounter delivery adapter for the shared nginx page-log reader."""

import re
import sys

import log_reader


def deliver(config, hits, key):
    counts = [
        {
            "path": hit["path"],
            "created_at": hit["time"],
            "user_agent": hit["user_agent"],
            "ref": hit["referrer"],
        }
        | ({"size": str(hit["width"])} if "width" in hit else {})
        | ({"ip": hit["ip"]} if not hit.get("delayed") else {})
        | ({"language": hit["language"]} if config.get("collectLanguage") and hit.get("language") else {})
        for hit in hits
    ]
    log_reader.post_json(
        config, "/api/v0/count", {"no_sessions": True, "hits": counts},
        {
            "Host": config["siteHost"],
            "Authorization": f"Bearer {key}",
            "X-Goatcounter-Import": "yes",
        },
        202,
        retry_rate_limit=True,
    )


def run(config, state_dir, key_file=None, resolve=None):
    key = None if resolve else log_reader.read_key(key_file)

    def send(hits):
        deliver(config, hits, key)

    identity = log_reader.cursor_source("goatcounter", config)
    log_reader.run(config, state_dir, identity, send, resolve)


def validate(config):
    if not re.fullmatch(r"[A-Za-z0-9.-]+", config["siteHost"]):
        raise log_reader.ImportFailure("invalid collector site host")


if __name__ == "__main__":
    sys.exit(log_reader.cli(run, validate, key_required=True))
