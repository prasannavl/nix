# Website telemetry and analytics destinations

The bound `ab.services.analytics` provides NixOS modules and evaluation-time
helpers. Each provider's `adapters.<name>.module` installs its collector,
endpoint settings and website bindings together. The instance module connects
`analytics.pageviews` and `analytics.events` selections to those providers. A
local collector starts when enabled. Remote bindings work independently of local
installation.

- `resolveInstances { selection, sources, localCollectors }` declares the
  instance-level collector and subscription options. It returns site
  `pageBindings`, per-adapter `collectorSettings` and assertions. Pass
  `websites.instances.select instances` for the active roles, the site's
  canonical origin records for attribution, and an explicit map of available
  adapters to local installation facts. The adapter owns dataset fields,
  supported signals and provider-specific origin defaults.
- `resolveWebsiteAttachments { adapter, sites, endpoints }` exposes the named
  attachment option for that adapter and converts enabled site bindings into
  lower-level log imports and event subscriptions. Reader identity and interval
  are retained through this conversion.
- `options` exposes shared reader and event fields for typed consumers.
  `namedEndpoints adapter endpoints` supplies the endpoint option and checks.
- `resolveEvents` compiles one adapter's typed service event bindings and
  producer facts into JavaScript preload modules and an inventory of feeds. Site
  attribution requires matching canonical origin facts from the producer and
  website. Service-wide bindings do not require an origin or public mount.
- `resolveImports { adapter, imports, sources, logFiles, local, user }`:
  options, requested source names, validation and independent native user
  services/path watchers/recovery timers. Source requests do not depend on
  resolved log paths.
- `endpoint local`: typed private collector endpoint selection. Local facts are
  explicit (enable/address/port, optional lifecycle unit).
- `adapters` owns each provider's destination schema, runtime settings, delivery
  module and dataset identity. The local GoatCounter and Umami modules use their
  adjacent Compose YAML files. The provider fills a project `.env` with the
  private listener settings and stages credentials or storage. A host that
  manages its own Umami migrations can set the Podman instance's `source` to its
  own Compose manifest. `options.localCollector name` supplies the common enable
  switch and private listener address.
- `checks`: reusable page-log and event delivery checks.

Each enabled website supplies a page source keyed by site name with its
`origin`, canonical `hostname` and `pageview` flag. An API that supports events
advertises a separate entry keyed by service name with its `protocol`,
`transport`, `unit` and optional `origin`. This allows a private API to emit
events before it publishes any HTTP paths. A remote collector supplies its
private endpoint. Websites publish managed log paths for their readers, and each
event source owns its systemd unit.

Nginx page records are provider-neutral. The reader checkpoints per destination;
ambiguous delivery requires explicit reconciliation. Product events use a
bounded, best-effort `node:diagnostics_channel` stream on Bun or Node. Delivery
adapters are isolated; no collector failure affects an application's successful
business transaction. State directory and unit identities are stable across this
extraction.

## Pageview ownership and browser telemetry

A site's optional `browserPageviews` lists canonical public routes supplied by
its application. These routes use browser presentation telemetry exclusively;
other document pages retain nginx HTML-request counting. AZ and HiState use the
shared route manifests for their application and Nix configuration. Protected
sites continue to use document pageviews.

The shared browser helper in `ab/core/packaging/web/solid-static/telemetry.mjs`
records the first visible presentation, distinct committed routes, and BFCache
restorations. Hash changes, prefetches, ordinary tab visibility changes, and
hydration do not create additional views. It uses a bounded IndexedDB outbox
(256 records, 24 hours; memory fallback), one uploader where Web Locks is
available, and request-driven flush/retry timers. No additional server-side
database, daemon, SDK, or persistent visitor ID.

The same-origin POST `/_telemetry/pageviews` carries the bodyless
`X-Telemetry-Batch` header: compact JSON arrays of at most 16 records, at most
4096 encoded bytes. Each starts with the canonical path and Unix time; an
optional referrer origin (string) and optional screen width (integer) follow, in
that order. Width is `screen.width` in CSS pixels at presentation, not viewport
width, physical resolution or a phone identifier. The importer limits widths to
1–32767 for GoatCounter's signed 16-bit storage. A missing width (including old
outbox rows and document-log hits) remains unknown. Nginx requires the enrolled
origin, an exact vhost, the valid route grammar, and its independent request
budget (2/s, burst 12; 60/min, burst 30). A successful 204 logs one batch
record. Rejected requests do not enter the product telemetry log. The log is not
a transactional acknowledgement; occasional browser loss/duplication is
accepted. Future service workers must keep this endpoint network-only. The
existing `analytics.*` bindings, log paths, credentials, and reader checkpoint
identities remain compatible; telemetry is the producer contract, analytics the
destination.

Browser timestamps are validated against receipt time (24-hour history, 60
seconds clock skew). Both adapters omit the receipt IP on delayed browser views;
Umami may still group those views using the importer connection and supplied UA.
Historical session and location attribution is not reliable. Umami's optional
`screen` string contains only the observed CSS width; neither adapter invents a
height. Both retain only origin-level referral metadata and optional base
language.

Page-log ownership is resolved in the nginx renderer: only static-serving
locations select document page logs; the dedicated browser intake selects batch
logs. Eligibility uses the original normalized URI and effective auth
namespaces, and requires no upstream response. The original query-free public
path survives index/SPA redirects. The producer bounds path, referrer and user
agent before escaping.

The reader distinguishes ineligible client paths from corrupt producer facts. It
rejects ambiguous/encoded reserved paths, drops oversized paths rather than
changing their identity, sanitizes bounded user agents and exports only valid
referrer origins. Typed time/IP and JSON/schema errors fail closed. A bounded
512 KiB record envelope also admits retained logs from the earlier unbounded
client-field format. Read a regular, no-follow file only after checking its
inventoried identity; process the observed size snapshot. Version-1 cursors may
include skipped counts (missing means zero). Skips commit with the batch cursor,
including explicit acceptance of a pending batch; no data or secret is added to
the journal. HTTP rejection alone is not proof of zero side effects, so
post-send failures still require explicit reconciliation rather than automatic
replay.

The shared
`maintenance { user, group, logs, consumers, metricsDirectory,
reopen, reclaim?, rotateBytes?, retainDays?, maxBytes? }`
constructor supplies one native systemd user service/timer. Managed log
declarations carry a path and a durable/best-effort choice; `resolveImports`
returns the resolved consumer facts (adapter, source settings and relative state
path). `resolveImports` and `maintenance` accept the same optional `namespace`
for reader units and state directories. Its default `abird` preserves existing
unit names, checkpoints and the `website-log-maintenance` timer. An alternate
namespace also qualifies the default maintenance job name. Pass `name` to give
that job a specific identity. Each additional job includes its unit name as the
`maintenance` label on every exported series. The default job keeps its existing
series. Assign each physical log family to one maintenance job and give it all
readers of that log. Maintenance accepts consumer state paths only within its
namespace.

Reader and maintenance use one v1 cursor-source projection, excluding
credentials and non-identity settings. It does not discover a host, container or
deployment account. The binder supplies reopen and optional rootless
ownership-repair commands.

Native logrotate schedules rename/create without automatic deletion. Linux read
leases prove writer closure; the existing per-consumer locks and cursor facts
guard retirement of durable rotations. No new checkpoint format, broker or
application-path work. Missing readers, unresolved delivery, unsupported leases,
unread data or ambiguous identity retain the file. The default per-family budget
is a cleanup target, not a physical quota. Provision storage isolation for a
hard limit. Health is published atomically as a textfile for the existing node
exporter/Vector pipeline; last-success markers are observational, not delivery
journals. Operational logs are best effort; standalone external log files are
observed but not managed. The [maintenance module](maintenance.nix) declares the
timer, retention jobs and metrics for each log family.

Native producers publish resolved unit/endpoint facts through the host binding;
service-owned attachments contribute deliveries, not a central subscription API.
Inventory and preloads share normalized selectors. Selector and runtime event
name bounds agree (50 ASCII characters); scalar string properties must be
bounded, well-formed text without control characters. The existing explicit
property allowlist, per-destination budget and receipt contract remain.

## Background delivery

The existing Python reader is activated by a systemd PathModified watcher. A
one-minute startup recovery and a configurable 15-minute inactivity timer cover
missed notifications/rotations. Each activation coalesces for two seconds, then
drains complete source records into provider-sized batches (GoatCounter 500,
Umami 100). Never split a source record across delivery boundaries. Work slices
are bounded to 20 batches or about five seconds between requests; the cursor
lock is released between slices. A partial tail remains unread.

Readers share `telemetry.slice` (CPU/IO weight 10, nice 10, low best-effort I/O
priority). Before a delivery they consult CPU/memory/IO PSI (initial avg10 some
thresholds 20%, 5%, 10%). Unavailable PSI falls back to the kernel resource
weights. Pressure and known pre-delivery failures defer with bounded exponential
backoff; the sleeping oneshot holds no cursor lock, and path notifications
cannot override backoff. Ambiguous delivery still requires explicit resolution.
The private providers themselves retain their existing deployment and resource
settings.

The public proxy uses the same telemetry rate-limit profile on exact
`/_telemetry/pageviews` routes, separate from ordinary website requests. Roll
out the origin and proxy together.

The existing maintenance job pauses new telemetry per log family when the
retained byte budget is reached or filesystem free space is below the configured
reserve (both default 512 MiB). A hidden sibling pause marker suppresses
document telemetry and returns 503 from the browser intake; normal requests and
signups continue. Unread records are never pruned to make room. This is a soft,
sampled guard, not a hard filesystem quota. Resume automatically after the
condition clears. Metrics expose `website_log_admission_paused`.

Optional real-browser qualification:
`PLAYWRIGHT_MODULE=/path/to/playwright CHROME=/path/to/chrome node
ab/core/packaging/web/tests/telemetry.browser.mjs`.
Use a disposable local origin; it creates no production telemetry.
