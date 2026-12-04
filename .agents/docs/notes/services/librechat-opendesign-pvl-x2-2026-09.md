# LibreChat and OpenDesign on pvl-x2, 2026-09

## Decision

`pvl-x2` gains two self-hosted apps ported from the abird stack:

- **LibreChat** — `hosts/pvl-x2/services/librechat.nix`, port `18094`, domain
  `librechat.p7log.com`.
- **OpenDesign** — `hosts/pvl-x2/services/opendesign.nix` plus the newly ported
  `pkgs/ext/opendesign/` package, port `18096`, domain `design.p7log.com`.

Both follow the pvl host-service pattern: they read their port and domain from
`stack.serviceRegistry` (`registry.portFor`, `registry.domains`,
`registry.urlPublicFor`), declare `exposedPorts.http.nginxHostNames`, and use
the registry entries now owned by `config/pvl/registry.nix`.

## Adaptations from abird

The abird originals (`hosts/abird-corp/services/{librechat,opendesign}.nix`) are
coupled to abird-only infrastructure and were changed as follows:

| Concern     | abird                                                  | pvl-x2                                                       |
| ----------- | ------------------------------------------------------ | ------------------------------------------------------------ |
| Auth        | Kanidm OIDC (`abird-id`, `OPENID_*`, client secret)    | local email/password; no IdM on pvl                          |
| AI endpoint | `ai.mkApi registry` against `abird-srv`                | Ollama plus every configured llama.cpp deployment            |
| Model list  | `ai.modelCatalog` minus embedding                      | Exact per-deployment admitted IDs, minus embedding           |
| Storage     | `/var/lib/abird/...`                                   | `/var/lib/pvl/...`                                           |
| Exposure    | `useUpstreamCsp` + registry subnet + Cloudflare tunnel | `nginxHostNames` only; no tunnel hostnames yet (LAN/tailnet) |
| Secrets     | Kanidm age secret + generated MEILI/CREDS/JWT          | generated MEILI/CREDS/JWT only                               |

LibreChat uses OpenAI-compatible `custom` endpoints with `apiKey: "ollama"`.
Each endpoint receives only its deployment's admitted model IDs. The PrismML
endpoint therefore offers `bonsai2:27b`; upstream llama.cpp and Ollama do not.

OpenDesign runs the `pkgs.opendesign` image with a `managedByokProvider`
override (`pvl-ai`, protocol `ollama`, model `qwen3.5:4b`) and an in-container
loopback proxy that bridges the app's fixed `127.0.0.1:11434` to the host Ollama
via `PVL_OLLAMA_BASE_URL`.

## Package ownership

`pkgs/ext/opendesign/{default.nix,sources.nix,managed-byok-provider.patch}` is a
verbatim copy of the abird unit:

- `sources.nix` is `github-tags` on `nexu-io/open-design`, pinned to `0.27.2`
  (`d9691d7a8ba21ab57c52916dcf07ea87598e04fc`). Use stock nixpkgs Node 24 (at
  least `24.22.0`) for both the image and native `better-sqlite3` rebuild. The
  managed provider seeds absent browser config only; saved personal choices
  survive the upgrade.
- Registered in `pkgs/manifest.nix`, so it is exposed as `pkgs.opendesign` and
  discovered by `scripts/update.sh --report` through `pkgs/ext/*/sources.nix`.
- No `update.sh`; the source report tracks the pin.

The first build is heavy (pnpm dependency fetch plus a native `better-sqlite3`
rebuild) and is not exercised by eval-only checks.

## Storage and secrets

- `/var/lib/pvl/librechat` (owned root for the parent, `1000:1000` for the
  `images`, `uploads`, `logs`, `skill`, `mongodb`, and `meilisearch` leaves).
- `/var/lib/pvl/opendesign` (owned `1001:1001`). Before upgrading, stop the
  OpenDesign daemon and take a cold backup of this entire state directory,
  preserving ownership. Retain the matching old image with that backup. To roll
  back, stop the daemon, restore the pre-upgrade state and start the old image
  against it; do not run the old image on a database opened by the new release.
- `librechat.env` is generated on first start by `preStart` (`MEILI_MASTER_KEY`,
  `CREDS_KEY`, `CREDS_IV`, `JWT_SECRET`, `JWT_REFRESH_SECRET`) and never
  committed.

## Consumer AI endpoint lists

All AI consumers list the AI device classes in **ROCm, NVIDIA, CPU** order so
the CPU fallback is always last:

- **Open WebUI** (`pvl-a1`, `pvl-l5`, `pvl-x2`): `OLLAMA_BASE_URLS` carries the
  Ollama device classes in that order, and `OPENAI_API_BASE_URLS` /
  `OPENAI_API_KEYS` carry the llama.cpp device classes as OpenAI-compatible
  `/v1` endpoints via `host.containers.internal` (ROCm `12000`, NVIDIA `13000`,
  CPU `11000`). The `pvl-x2` instance was also corrected from the legacy
  singular `OLLAMA_BASE_URL` on `127.0.0.1` to the plural `OLLAMA_BASE_URLS` on
  `host.containers.internal`.
- **LibreChat** (`pvl-x2`): four `endpoints.custom` entries — Ollama,
  `Pvl llama.cpp ROCm`, `Pvl Prism ROCm`, and `Pvl llama.cpp CPU` — each with
  both an exact per-deployment `models.default` array and `fetch: true`, with
  CPU last. `pvl-x2` has no NVIDIA class, so it is omitted.
- **OpenDesign** (`pvl-x2`): only one `managedByokProvider` is supported by the
  package, so it stays on the Ollama endpoint; it cannot list multiple backends.

The lists come from `config.services.ai.consumersFor defaultHost`, a shared pure
projection in `lib/services/ai` returning a per-backend view (`ollama`,
`llama`): ordered `endpoints` carrying exact `modelIds`, native `urls`, OpenAI
`openaiUrls`, `default` / `openaiDefault` primaries, and `byDevice` /
`openaiByDevice` lookups. Open WebUI joins `ollama.urls` / `llama.openaiUrls` /
`llama.apiKeys`; LibreChat generates one custom endpoint per `llama.endpoints`
entry and one from the primary Ollama descriptor; OpenDesign uses
`ollama.default` (guarded). Ordering is deployment declaration order, with all
GPU runtimes declared before the CPU fallback.

## Exposure

LAN/tailnet only for now: nginx proxy vhosts are generated, but `cloudflare`
tunnel hostnames are intentionally not declared. Adding them later is a
follow-up: add `tunnels` (or `cfTunnelNames`) on the exposed port and the
matching external DNS record.

## Deploy finding: LibreChat custom endpoint requires `models.default`

The first `pvl-x2` deploy failed health checks: `pvl-librechat-verify.service`
went failed and `pvl-librechat-ready.target` stayed inactive. The `api`
container exited 1 with `Invalid custom config file at /app/librechat.yaml` /
`endpoints.custom[1].models.default: expected array, received undefined`.

LibreChat validates every `endpoints.custom` entry and requires a
`models.default` array; `fetch: true` alone is not enough. Each entry now
carries the exact model IDs admitted to its deployment plus `fetch: true`; this
matters for side-by-side engines such as PrismML, which serves Bonsai but not
the upstream llama.cpp set. The mongo/meilisearch containers were healthy; only
the api config was rejected.

Symptom pattern to remember: a compose `*-verify.service` failure with an
`*-ready.target` inactive and a healthy-looking main service usually means the
main container exited right after start. Check `podman ps -a` and the app
container logs, not just the unit status.

## Config rendering

`hosts/pvl-x2/services/librechat.nix` builds `endpoints.custom` from one
`customEndpoint` shape — the primary Ollama endpoint plus one per
`consumers.llama.endpoints` device class — and renders it with
`(pkgs.formats.yaml {}).generate`, the same idiom as `lib/incus`. This replaced
a hand-indented YAML string, so the config is declarative and the mounted
artifact stays canonical block YAML.

## Validation

- `pvl-x2` evaluates with zero failed assertions.
- `librechat` renders with `18094:3080`, `DOMAIN_CLIENT`/`DOMAIN_SERVER` =
  `https://librechat.p7log.com`, and the Ollama base URL
  `http://host.containers.internal:12434/v1`.
- `opendesign` renders with `18096:7456` and
  `OD_ALLOWED_ORIGINS=https://design.p7log.com`.
- `nginx-proxy-vhosts` includes `librechat-http` and `opendesign-http`, and the
  nginx instance `wants` both backends.
- `nix run .#lint` passes.

### OpenDesign 0.27.2 package checks

On stock Node `24.22.3`, the patched source passed all 87 managed-provider,
config and preference tests with the synthetic provider. A separate
`better-sqlite3` rebuild passed in-memory integrity and teardown checks. The
full `lib-opendesign-managed-byok-provider` image was evaluated, not built; its
pnpm closure, image boot and state migration remain unqualified here.

## Follow-ups

- Add Cloudflare tunnel hostnames and DNS for both apps when public access is
  wanted.
- Decide whether LibreChat registration stays open after the first account
  (`ALLOW_REGISTRATION` is currently `true`).
- Consider a dedicated role (`services.ai.roles.main`) on `pvl-x2` so OpenDesign
  and LibreChat default to an explicit model instead of the `qwen35-4b`
  fallback.
