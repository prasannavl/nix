# One metric contract for ingestion and dashboard queries.
{
  requestDuration = "website_http_request_duration_seconds";
  upstreamDuration = "website_http_upstream_duration_seconds";
  job = "nginx-requests";
  probeJob = "http-probe";
  labels = ["site" "route" "method" "status_class" "host" "boundary" "job"];
  buckets = [0.001 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1 2.5 5 10 30 60];
}
