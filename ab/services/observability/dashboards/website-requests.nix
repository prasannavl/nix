# Grafana/Prometheus: select one serving boundary; probes are independent.
{
  datasource,
  uid,
  title ? "Website requests",
  defaultBoundary ? "ingress",
}: let
  scope = ''boundary="$boundary",site=~"$site",route=~"$route"'';
  window = "[$__rate_interval]";
  metrics = import ../request-metrics.nix;
  request = metrics.requestDuration;
  rate = metric: extra: "sum by (site) (rate(${metric}{${scope}${extra}}${window}))";
  total = rate "${request}_count" "";
  errors = rate "${request}_count" '',status_class="5xx"'';
  panel = id: title: unit: targets: {
    inherit id title datasource targets;
    type = "timeseries";
    gridPos = {
      x =
        if builtins.bitAnd id 1 == 1
        then 0
        else 12;
      y =
        builtins.div (id - 1) 2 * 8;
      w = 12;
      h = 8;
    };
    fieldConfig.defaults.unit = unit;
  };
  target = refId: expr: legendFormat: {inherit refId expr legendFormat;};
  durations = metric:
    map (q:
      target q.ref "histogram_quantile(${q.quantile}, sum by (le, site) (rate(${metric}_bucket{${scope}}${window})))" "{{site}} p${q.p}") [
      {
        ref = "A";
        quantile = "0.50";
        p = "50";
      }
      {
        ref = "B";
        quantile = "0.95";
        p = "95";
      }
      {
        ref = "C";
        quantile = "0.99";
        p = "99";
      }
    ];
  variable = name: query: {
    inherit name query datasource;
    type = "query";
    includeAll = true;
    multi = true;
    allValue = ".*";
    refresh = 1;
    current = {
      text = "All";
      value = "$__all";
    };
  };
in
  assert builtins.elem defaultBoundary ["ingress" "origin"]; {
    inherit uid title;
    description = "Request volume, failures and latency at a selected nginx boundary; not browser rendering time.";
    tags = ["websites"];
    schemaVersion = 39;
    time = {
      from = "now-6h";
      to = "now";
    };
    templating.list = [
      {
        name = "boundary";
        type = "custom";
        query = "ingress,origin";
        current = {
          text = defaultBoundary;
          value = defaultBoundary;
        };
        multi = false;
        includeAll = false;
      }
      (variable "site" ''label_values(${request}_count{boundary="$boundary"}, site)'')
      (variable "route" ''label_values(${request}_count{boundary="$boundary",site=~"$site"}, route)'')
    ];
    panels = [
      (panel 1 "Completed requests per second" "reqps" [(target "A" total "{{site}}")])
      (panel 2 "Server error rate (5xx)" "percentunit" [
        (target "A" "((${errors}) or (0 * (${total}))) / (${total})" "{{site}}")
      ])
      (panel 3 "Total request duration" "s" (durations request))
      (panel 4 "Upstream response duration" "s" (durations metrics.upstreamDuration))
      (panel 5 "Synthetic HTTP success" "percentunit" [
        (target "A" ''avg_over_time(probe_success{job="${metrics.probeJob}"}[$__rate_interval])'' "{{probe}} · {{host}}")
      ])
      (panel 6 "Synthetic HTTP duration" "s" [
        (target "A" ''probe_duration_seconds{job="${metrics.probeJob}"}'' "{{probe}} · {{host}}")
      ])
      (panel 7 "Analytics importer lag" "bytes" [
        (target "A" "website_analytics_import_lag_bytes" "{{consumer}} · {{maintenance}} · {{host}}")
      ])
      (panel 8 "Time since import or maintenance" "s" [
        (target "A" "time() - (website_analytics_import_last_success_timestamp_seconds > 0)" "{{consumer}} · {{maintenance}} · {{host}}")
        (target "B" "time() - website_log_maintenance_timestamp_seconds" "{{maintenance}} · {{host}}")
      ])
      (panel 9 "Analytics and retention faults" "short" [
        (target "A" "website_analytics_import_pending" "pending · {{consumer}} · {{maintenance}} · {{host}}")
        (target "B" "1 - website_analytics_import_state_valid" "invalid/missing · {{consumer}} · {{maintenance}} · {{host}}")
        (target "C" "1 - website_log_maintenance_ok" "{{maintenance}} failed · {{host}}")
        (target "D" "website_log_blocked_rotations" "blocked rotations · {{source}} · {{maintenance}} · {{host}}")
        (target "E" "website_log_proof_failed" "writer proof failed · {{source}} · {{maintenance}} · {{host}}")
        (target "F" "1 - website_log_rotation_ok" "rotation failed · {{source}} · {{maintenance}} · {{host}}")
        (target "G" "1 - website_analytics_import_active_present" "missing active log · {{consumer}} · {{maintenance}} · {{host}}")
        (target "H" "website_log_maintenance_deferred" "deferred · {{phase}} · {{maintenance}} · {{host}}")
      ])
      (panel 10 "Managed log storage budget" "percentunit" [
        (target "A" "website_log_retained_bytes / website_log_budget_bytes" "{{source}} · {{maintenance}} · {{host}}")
      ])
    ];
  }
