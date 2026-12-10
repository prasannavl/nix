# Shared Vector ingress and signal routing. Callers supply deployment endpoints
# and explicit TLS settings; null preserves an intentionally plaintext listener.
{lib}: {
  victoria,
  ingressTls,
  victoriaTls ? null,
  nats ? null,
  listenAddresses ? {
    logs = "0.0.0.0:6000";
    metrics = "0.0.0.0:6001";
    traces = "0.0.0.0:6002";
  },
  dataDirectory ? "/var/lib/vector",
}:
assert builtins.attrNames listenAddresses == ["logs" "metrics" "traces"]; {
  data_dir = dataDirectory;

  sources = lib.mapAttrs' (signal: address:
    lib.nameValuePair "${signal}_src" ({
        type = "vector";
        version = "2";
        inherit address;
      }
      // lib.optionalAttrs (ingressTls != null) {tls = ingressTls;}))
  listenAddresses;

  transforms =
    {
      metrics_remote_write_relabel = {
        type = "remap";
        inputs = ["metrics_src"];
        source = ''
          if !exists(.tags) || !is_object(.tags) {
            .tags = {}
          }

          host = string(.tags.host) ?? string(.host) ?? null
          if host != null && host != "" {
            .tags.host = host
          }

          instance = string(.tags.instance) ?? string(.instance) ?? null
          if instance != null && instance != "" {
            .tags.instance = instance
          } else if exists(.tags.host) {
            .tags.instance = .tags.host
          }

          job = string(.tags.job) ?? string(.job) ?? null
          if job != null && job != "" {
            .tags.job = job
          }
        '';
      };
    }
    // lib.optionalAttrs (nats != null) {
      nats_metrics_to_log = {
        type = "metric_to_log";
        inputs = ["metrics_remote_write_relabel"];
        host_tag = "host";
        metric_tag_values = "full";
      };
      nats_traces_to_log = {
        type = "trace_to_log";
        inputs = ["traces_src"];
      };
    };

  sinks =
    {
      victorialogs =
        {
          type = "http";
          inputs = ["logs_src"];
          uri = "${victoria.logs}/insert/jsonline?_stream_fields=host,service&_msg_field=message&_time_field=timestamp";
          method = "post";
          encoding.codec = "json";
          framing.method = "newline_delimited";
          request.headers."Content-Type" = "application/stream+json";
        }
        // lib.optionalAttrs (victoriaTls != null) {tls = victoriaTls;};

      victoriametrics =
        {
          type = "prometheus_remote_write";
          inputs = ["metrics_remote_write_relabel"];
          endpoint = "${victoria.metrics}/api/v1/write";
          healthcheck.enabled = false;
        }
        // lib.optionalAttrs (victoriaTls != null) {tls = victoriaTls;};

      victoriatraces = {
        type = "opentelemetry";
        inputs = ["traces_src"];
        protocol =
          {
            type = "http";
            uri = "${victoria.traces}/insert/opentelemetry/v1/traces";
            method = "post";
            encoding.codec = "otlp";
          }
          // lib.optionalAttrs (victoriaTls != null) {tls = victoriaTls;};
      };
    }
    // lib.optionalAttrs (nats != null) (lib.mapAttrs' (signal: input:
      lib.nameValuePair "nats_${signal}" ({
          type = "nats";
          inputs = [input];
          url = nats.url;
          connection_name = "vector-hub-${signal}";
          subject = nats.subjects.${signal};
          encoding.codec = "native_json";
        }
        // lib.optionalAttrs ((nats.tls or null) != null) {tls = nats.tls;})) {
      logs = "logs_src";
      metrics = "nats_metrics_to_log";
      traces = "nats_traces_to_log";
    });
}
