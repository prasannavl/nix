# Observability

`ab.services.observability` exposes four independent components.

| Component                                                                                            | Inputs and behavior                                                                                                                                                                                                              |
| ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `vectorAgent.module`                                                                                 | NixOS module for the host-local Vector agent. The host supplies the hub addresses and mTLS credentials.                                                                                                                          |
| `nginxAgent { exporter, logPath, boundary, user, group }`                                            | Connects the nginx exporter and the local request file to the agent. Creates a private log file with tmpfiles. The host provides its directory and imports the agent module.                                                     |
| `vectorHub.settings { victoria, ingressTls, victoriaTls?, nats?, listenAddresses?, dataDirectory? }` | Builds native Vector settings for VictoriaLogs, VictoriaMetrics and VictoriaTraces. Pass explicit TLS settings or `ingressTls = null` for a plaintext listener. Optional NATS sinks take a URL, subjects and transport settings. |
| `dashboards.websiteRequests { datasource, uid, title?, defaultBoundary? }`                           | Builds a Grafana dashboard with the same timing metrics and histogram buckets as the agent.                                                                                                                                      |

Each hub host owns its Compose YAML, ports, state, credentials and dependencies.
See the [Abird hub](../../../hosts/abird-obs/services/vector-hub.nix) and the
[Gap3 hub](../../../hosts/gap3-rivendell/services/vector-hub.nix).

## Request records

When `services.vector-agent.nginxRequests.enable` is set, the agent tails the
configured file and its rotated copies. Full nginx rows feed both structured
logs and timing histograms. Metrics-only rows feed histograms with bounded site,
route, method and status-class labels. Aliases share the canonical site label.
The virtual host and exact status appear only in full records. Missing upstream
timings produce no upstream observations.

The dashboard selects one serving boundary (`ingress` or `origin`) per query. It
also shows named HTTP probe results and, when the analytics maintenance job
publishes textfile metrics, reader lag, pending records and log storage use.
`services.vector-agent.httpProbes` is an optional map from probe name to URL.
Each configured probe is scraped through a loopback blackbox exporter.

The [storage check](tests/request-storage.nix) sends fixture rows from a real
agent through a local mTLS hub to VictoriaMetrics, then queries the resulting
series. Production addresses, certificates and retention belong to the host.
