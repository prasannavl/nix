# Review of the shared source

These findings were reproduced against the **same component bytes** as Abird
`47aba00ec`. They are not omissions from the port. Preserve the complete `ab/`
tree rather than quietly patching PVL, disabling a test or claiming the
behaviors passed. There is no corresponding live PVL website rollout in this
change.

## Findings for upstream

| Area                                       | Observation                                                                                                                                                                                                                                                                                                                                                          | Acceptance for a shared fix                                                                                                                                   |
| ------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Browser telemetry (`3c5e4ff1d`)            | In real Chrome for Testing 147, the full browser fixture restored a page from back/forward cache and timed out. Four events had arrived; the fifth remained in IndexedDB while the origin-wide flush lock was held. A control removing the flush from `pagehide` delivered all five. Headless-shell success without actual restoration is not coverage of this case. | Avoid holding the Web Lock across a frozen page. Re-run the fixture with an actual BFCache restore, assert the queue drains and retain the offline/429 cases. |
| Nginx telemetry (`3c5e4ff1d`)              | Two independently rendered fragments using browser pageviews each pass `nginx -t` alone, but the combined server config declares the same `limit_req_zone` twice. Suppressing the second shared HTTP preamble is not sufficient.                                                                                                                                     | Emit the zone once per HTTP configuration or give independent zones distinct names. Test both single- and multi-fragment configurations.                      |
| Static validator (`ac60f0511`)             | A page referring to `/asset.js/` passes validation if the regular file `asset.js` exists. Serving the installed root returns 404 for that URL: normalization lost the trailing slash.                                                                                                                                                                                | Preserve the distinction between a file and a URL requiring a directory; test both paths against the installed root.                                          |
| Fallback popover positioning (`e4b34335d`) | Without CSS anchor positioning, attaching the fallback to an already open panel did not set its position variables until a resize.                                                                                                                                                                                                                                   | Measure an initially open panel on attachment; retain closed-panel and resize behavior.                                                                       |

Two compatibility notes:

- The new Nginx maps cause a nonfatal `variables_hash` sizing warning in the
  complete x2 fixture. `nginx -t`, all proxy routes and the status/default
  responses still passed. A fixture with HTTP `variables_hash_bucket_size 128;`
  no longer warned. No host override or default-tuning patch was needed to port
  the renderer.
- The config-family constructor now requires a canonical DNS hostname for the
  primary public domain even with no secondary domains. A trailing-dot FQDN or
  IPv4 literal previously accepted as `domain` is rejected. Neither PVL stack
  uses those forms. This is distinct from the private addresses accepted by
  `ab.services.support`.

## Documentation boundaries

Three donor-relative example links in the byte-exact component guides do not
resolve in PVL: the AZ product in the Bun README, and the Abird/Gap3 hosts in
the observability README. Do not add dummy packages or host files to satisfy
them. The PVL [packaging](../../../../../docs/flake-package.md) and
[observability](../../../../../docs/observability.md) guides link to local
fixtures and public constructors. The PostgreSQL component README uses the
donor's check name;
[the receiver guide](../../../../../docs/services.md#shared-service-checks)
gives the real `lib-postgres-policy` target. Making all four references
repository-neutral in Abird would avoid this caveat on the next port.
