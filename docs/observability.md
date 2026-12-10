# Vector agents and hubs

Import `ab.services.observability.vectorAgent.module` on a host that ships
telemetry. Enable `services.vector-agent.enable` and set `hub.logsAddress` and
`hub.metricsAddress` under `services.vector-agent`; `hub.tracesAddress` is
required when OTLP is enabled. The agent requires mTLS: set
`hub.tls.enable = true` and provide `caCertPath`, `clientCertPath` and
`clientKeyPath` under `hub.tls` as runtime paths. When dialing an IP address
with a certificate issued for a DNS name, set
`services.vector-agent.hub.tls.serverName` to that name.

`ab.services.observability.vectorHub.settings` builds the receiving Vector
configuration. The host owns the listener ports, volumes and credentials. Select
listener TLS separately from the transport to the Victoria backends; a TLS
listener requires matching sender settings. The scrape relabel transform on the
agent sets the cross-host `host` label and the canonical `instance` and `job`
labels.

## Request records and probes

The shared Vector agent can read nginx request records from a local file when
`services.vector-agent.nginxRequests.enable` is set. Set `logPath` to the file
written by nginx and `boundary` to `origin` or `ingress`. Full records produce
structured logs and timing histograms. Metrics-only records feed the histograms.
A dashboard selects one boundary to avoid counting the same request twice.

`services.vector-agent.httpProbes` maps probe names to target URLs. Configuring
a probe adds a loopback blackbox exporter and a scrape to the existing agent.
The map defaults to empty. Hub settings and the Grafana dashboard are available
as independent constructors. See the
[component API](../ab/services/observability/README.md) for their inputs.
