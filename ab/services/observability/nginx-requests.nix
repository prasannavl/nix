# Shared Vector fragment. Bounded labels and locally aggregated histograms.
{
  lib,
  host,
  logPath,
  boundary,
}: let
  metrics = import ./request-metrics.nix;
  decimal = "[0-9]{1,12}([.][0-9]{1,9})?";
in {
  sources.nginx_requests = {
    type = "file";
    include = [logPath "${logPath}.*"];
    exclude = ["*.gz" "*.xz" "*.zst" "*.bz2"];
    read_from = "beginning";
    fingerprint.strategy = "device_and_inode";
    max_line_bytes = 8192;
    rotate_wait_secs = 600;
  };
  transforms = {
    nginx_request_sample = {
      type = "remap";
      inputs = ["nginx_requests"];
      drop_on_error = true;
      drop_on_abort = true;
      source = ''
        row = object!(parse_json!(.message))
        site = string!(row.site)
        route = string!(row.route)
        method = string!(row.method)
        if length(site) > 253 || !match(site, r'^[A-Za-z0-9_.*:-]+$') ||
           length(route) > 256 || !match(route, r'^[A-Za-z0-9_/.-]+$') ||
           !includes(["GET","HEAD","POST","PUT","PATCH","DELETE","OPTIONS","CONNECT","TRACE","OTHER"], method) ||
           !match(string!(row.duration), r'^${decimal}$') { abort }

        . = {
          "host": ${builtins.toJSON host},
          "job": ${builtins.toJSON metrics.job}, "boundary": ${builtins.toJSON boundary},
          "site": site, "route": route, "method": method, "duration_seconds": to_float!(row.duration)
        }
        if exists(row.status_class) {
          class = string!(row.status_class)
          if !includes(["1xx","2xx","3xx","4xx","5xx","other"], class) { abort }
          .status_class = class
        } else {
          # Legacy full rows may predate vhost.
          vhost = string(row.vhost) ?? site
          status = string!(row.status)
          if length(vhost) > 253 || !match(vhost, r'^[A-Za-z0-9_.*:-]+$') ||
             !match(status, r'^[1-5][0-9]{2}$') { abort }
          . = merge(., {
            "timestamp": parse_timestamp!(string!(row.time), format: "%+"),
            "service": "nginx", "message": "HTTP request", "vhost": vhost,
            "method": method, "status": status, "status_class": slice!(status, 0, 1) + "xx",
            "bytes_sent": to_int!(row.bytes)
          })
        }
        # Missing or incomplete upstream attempts are not zero.
        for_each({"upstream": row.upstream, "connect": row.connect, "header": row.header}) -> |name, value| {
          raw = string(value) ?? ""
          if match(raw, r'^${decimal}(\s*[,:]\s*${decimal})*$') {
            total = 0.0
            for_each(split(raw, r'\s*[,:]\s*')) -> |_i, attempt| {
              total = total + to_float!(attempt)
            }
            . = set!(., [name + "_seconds"], total)
          }
        }
      '';
    };
    nginx_request_log = {
      type = "filter";
      inputs = ["nginx_request_sample"];
      condition = "exists(.status)";
    };
    nginx_request_observations = {
      type = "remap";
      inputs = ["nginx_request_sample"];
      source = ''
        tags = {
          ${lib.concatMapStringsSep ", " (name: ''"${name}": .${name}'') metrics.labels}
        }
        durations = {"${metrics.requestDuration}": .duration_seconds}
        if exists(.upstream_seconds) { durations.${metrics.upstreamDuration} = .upstream_seconds }
        events = []
        for_each(durations) -> |name, seconds| {
          buckets = []
          counted = false
          for_each(${builtins.toJSON metrics.buckets}) -> |_i, limit| {
            hit = !counted && to_float!(seconds) <= to_float(limit)
            count = if hit { 1 } else { 0 }
            buckets = push(buckets, {"upper_limit": to_float(limit), "count": count})
            counted = counted || hit
          }
          events = push(events, {"name": name, "tags": tags, "kind": "incremental", "aggregated_histogram": {"buckets": buckets, "count": 1, "sum": to_float!(seconds)}})
        }
        . = events
      '';
    };
    nginx_request_histograms = {
      type = "log_to_metric";
      inputs = ["nginx_request_observations"];
      all_metrics = true;
    };
    nginx_request_rollup = {
      type = "aggregate";
      inputs = ["nginx_request_histograms"];
      interval_ms = 10000;
    };
  };
}
