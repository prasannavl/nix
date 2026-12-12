# PVL-X2 Stirling-PDF Unpublished Image Pin (2026-09)

## Incident

The 2026-09-29 `fleet deploy --dirty` failed at phase 3 (acquire deployment
artifacts) for `pvl-x2`. The `prefetch-podman-image` helper exhausted its
retries pulling `docker.stirlingpdf.com/stirlingtools/stirling-pdf:3.0.1`, and
every attempt returned:

```text
manifest unknown
```

Commit `c1ded27d` (`chore(pvl-x2): refresh service pins`) changed the
Stirling-PDF pin from `2.14.3` to `3.0.1` and labelled it a major bump. The
upstream GitHub release `v3.0.1` exists, but its container image tag was never
published: the registry's newest comparable tag is `3.0.0`, which `latest` also
points at.

## Root cause

`scripts/support/podman-image-updater.py` resolves repository images that track
GitHub releases through `RELEASE_TAG_REPOSITORIES`. `latest_known_tag` returned
`latest_release_tag` directly, so a GitHub release with no corresponding
registry image was proposed as an update and then written into the Nix pin.

A second latent defect blocked the registry-side guard that would have caught
this: `request_json` sent urllib's default `Python-urllib/3.13` User-Agent, and
the Cloudflare front-end on `docker.stirlingpdf.com` answers that UA with HTTP
403 before the registry can issue its Bearer challenge. Registry tag lookups for
that host could not succeed at all.

## Decision

- Pin Stirling-PDF to the newest published image tag, `3.0.0`.
- Only trust a GitHub release tag when the registry actually carries the
  matching image tag; otherwise fall back to the registry's published tags.
- Send an explicit `HTTP_USER_AGENT` from `request_json` so Cloudflare-fronted
  registries return their normal auth challenge instead of HTTP 403.

## Validation

- `scripts/support/tests/test_podman_image_updater.py` passes (53 tests),
  including a new regression case where GitHub release `v3.0.1` is not yet
  published and the resolver stays on `3.0.0`.
- Live resolution returns `stirling-pdf 2.14.3 -> 3.0.0` (never `3.0.1`) while
  still reporting GitHub `releases/latest` as `3.0.1`.
- The updater's `--report` evaluated the flake and reported
  `stirling-pdf: 3.0.0 [latest]` with no bogus update.
- The remaining operator step was a re-run of the fleet deploy to confirm the
  acquire phase pulled the corrected image.

## December: published tag, exhausted proxy quota

The `3.6.0` tag was published. On December 13, `pvl-x2` received HTTP 429 with
zero remaining pulls from the vendor proxy, but Docker Hub returned HTTP 200 for
the same publisher and tag (index digest
`sha256:e24e3c603598dd45ca54a50d6e82a8cafb211e7bd3bc1e4530e404d4d8f8d6b1`). Use
`docker.io/stirlingtools/stirling-pdf:3.6.0` and Docker Hub's own tag inventory
instead of the vendor proxy and release-feed fallback.

An interrupted pre-activation pull left a stale project-mutation marker.
Acquisition deferred, then the old stop helpers refused to mutate a runtime that
was not preflight-clean. The switch also stopped and restarted the shared user
hold-readiness gate, propagating stops to otherwise unchanged units. Systemd
killed Aardvark in the Dockge cgroup and also killed rootless port proxies;
running container inventory alone no longer indicated healthy services. The host
manager restored the prior generation but not the lost runtime helpers.

- Use the old generation's generated per-user runtime preflight, then
  `podman-composectl restart-managed pvl` as the owning user when both shared
  DNS and published ports have been lost. Confirm every declared auto-start
  ready target; retry a remaining leaf by stopping its main unit and starting
  its ready target. After the Feishin leaf retry, all 21 auto-start targets were
  ready and neither systemd manager reported failed units. The previous system
  generation stayed active throughout recovery.
- The direct `3.6.0` image pulled successfully as `pvl` (`linux/amd64`) without
  starting a container. The new generation has not been deployed.
- Keep image-only acquisition under the rootless lock without writing a
  project-mutation marker. Reload the hold-readiness gate in place across
  generation changes. Expose the store-qualified `systemd-run` to Netavark so it
  can scope Aardvark independently of the Compose unit that launched it.
