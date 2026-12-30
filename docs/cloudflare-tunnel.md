# Cloudflare Tunnel

Cloudflare Tunnel model for repo-managed hosts.

## Source Of Truth

- Host tunnel wiring: `hosts/<host>/cloudflare.nix`
- Host adapter: `hosts/common/host-managed-tunnel.nix`
- Cloudflare runtime: AZ’s `lib/runtime/network/tunnels/cloudflare.nix`
- Listener declarations and tunnel projections: AZ’s `lib/stack/tunnels/`
- Tunnel objects and routes: `tf/cloudflare-platform/`
- Tunnel DNS hostnames: `tf/cloudflare-dns/dns.auto.tfvars`
- Host listener publications: `tunnels` on
  `services.podman-compose.<stack>.instances.<name>.exposedPorts.<port>`

## Outcome: Expose A Host Through An Existing Tunnel

Use the existing host tunnel when these are all true:

- same host
- same trust boundary
- same operator ownership
- same listener or same nginx layer

Typical pattern:

- one tunnel object per host
- many public hostnames on that tunnel
- nginx or the local listener routes by `Host` and path

## Outcome: Add A New Public Hostname To A Tunnel-Backed Host

Required changes:

1. Add the hostname to the listener exposed through the tunnel.
2. Add the public DNS record pointing at the tunnel domain.

For nginx-backed listeners, add the hostname to the Cloudflare publication on
the exposed port.

Example:

```nix
exposedPorts.http = {
  port = 8000;
  openFirewall = true;
  tunnels = [{
    kind = "cloudflare";
    hostNames = ["example.com" "api.example.com"];
  }];
};
```

DNS example:

```hcl
{
  key     = "cname-api"
  content = "9b4d8502-ff4d-4ebe-8c33-ad55e7737c57.cfargotunnel.com"
  name    = "api"
  proxied = true
  ttl     = 1
  type    = "CNAME"
}
```

Use a durable `key` that does not depend on list order. Inserting another DNS
record nearby must not change the Terraform identity of existing records.

Result:

- Cloudflare resolves `api.example.com` to the tunnel
- cloudflared receives the request for that hostname
- the published host listener receives the request

## Outcome: Add A New Tunnel

Create a separate tunnel only when you need a real boundary:

- different host or failure domain
- different credentials or rotation boundary
- different ownership or operational lifecycle
- different security policy
- different transport requirements

Repository surfaces:

- tunnel object: `tf/cloudflare-platform/tunnels.auto.tfvars`
- host runtime config: `hosts/<host>/cloudflare.nix`
- credentials secret: `data/secrets/globals/cloudflare/tunnels/*.json.age`

Do not create a second tunnel just to add another hostname on the same host.

## Runtime Model

Cloudflare has two separate concerns:

- DNS maps a public hostname to `<tunnel-uuid>.cfargotunnel.com`
- host runtime config maps that hostname to a local origin

Both must exist.

Missing DNS:

- hostname does not resolve to the intended tunnel

Missing host ingress entry:

- Cloudflare can resolve the tunnel hostname but the tunnel does not serve that
  hostname

## Repo Model

### Terraform Platform

`tf/cloudflare-platform/tunnels.auto.tfvars` owns tunnel objects:

```hcl
tunnels = {
  "edge" = {
    name       = "edge"
    config_src = "local"
  }
}
```

This does not define per-hostname ingress for local-config tunnels.

### Host Runtime

`hosts/<host>/cloudflare.nix` wires the host-managed tunnel:

- `tunnelId`
- credential secret
- derived `ingress`
- edge IP policy

Common pattern:

```nix
{ab, config, lib, stack, ...}: let
  mkHostManagedTunnel = import ../common/host-managed-tunnel.nix {
    inherit ab config lib stack;
  };
in
  mkHostManagedTunnel {
    tunnel = {
      kind = "cloudflare";
      id = "<tunnel-uuid>";
      credentialsStoreName = "edge-main.json.age";
    };
    ingress = config.services.podman-compose-tunnel-projection.pvl.ingress.cloudflare;
    edgeIPVersion = "auto";
  }
```

### Derived Ingress

`config.services.podman-compose-tunnel-projection.<stack>.ingress.cloudflare`
maps the hostnames in Cloudflare port publications to their local origin URLs.

For nginx listeners this is usually:

- `hostname -> http://127.0.0.1:<listener-port>`

### DNS

`tf/cloudflare-dns/dns.auto.tfvars` publishes the public hostname to the tunnel
domain.

Example:

- `example.com -> 9b4d...cfargotunnel.com`
- `api.example.com -> 9b4d...cfargotunnel.com`
- `ssh.example.com -> 55eb...cfargotunnel.com`

Different hostnames may point to different tunnels. Hostnames on the same host
often point to the same tunnel.

## Verification

Check all three layers:

1. DNS record exists for the public hostname.
2. Host tunnel ingress contains the hostname.
3. Local origin is healthy behind the host listener.

Useful checks:

- `nix eval --json .#nixosConfigurations.<host>.config.services.podman-compose-tunnel-projection.<stack>.ingress.cloudflare`
- inspect `tf/cloudflare-dns/dns.auto.tfvars`
- inspect `hosts/<host>/cloudflare.nix`
- verify local origin port before debugging Cloudflare

## Related Docs

- [`docs/nginx.md`](./nginx.md)
- [`docs/podman-compose.md`](./podman-compose.md)
- [`tf/cloudflare-platform/README.md`](../tf/cloudflare-platform/README.md)
- [`tf/cloudflare-dns/README.md`](../tf/cloudflare-dns/README.md)
