{pkgs}: let
  stack = (import ../../../ab).stack;
  registryFor = stack.registry.fromCatalog {
    roles.proxy = {
      host = "front";
      octet = 10;
    };
    services.proxy.reader.ports.http.port = 8080;
    hostnameGroups.public = ["@"];
    limits = {};
  };
  base = {
    protectedServices.active.reader = ["staff"];
    declarations = [
      {
        http.proxies.front = {
          service = "reader";
          domain = "public";
        };
      }
    ];
  };
  assemble = ingress:
    (stack.config.family {
      accountData = {
        rawUserdata = {};
        rawGroupData = {};
      };
      defaults = {
        org = "example";
        identitySuffix = "example.test";
        secrets = {
          directory = "/fixture";
          labelRoot = "fixture";
        };
        fabric.addressBases.ipv4 = "10.20";
      };
      registryFor = registryFor;
      stackDefinitions.docs = {
        ingress = ingress;
        env = "test";
        domain = "docs.example.test";
        publicDomains.manual.name = "manual.example.test";
        internalDomain = "docs.internal";
        enableExternalConnectors = false;
        tunnels = {};
        instances.proxy = {};
        activeEndpointGroup = "active";
        endpointGroups = {
          active.weight = 100;
          standby = {
            weight = 0;
            subnetId = 11;
          };
        };
        network = {
          project = "docs";
          subnetId = 10;
        };
      };
    }).stacks.docs;
  assembled = assemble base;
  inherit (assembled.topology.placements) active standby;
  proxy = active.ingress.declarations.http.proxies.staff;
  rejects = value: !(builtins.tryEval (builtins.deepSeq value true)).success;
in
  assert assembled.ingress == active.ingress;
  assert active.ingress.protectedHosts == ["staff.docs.example.test"];
  assert active.tunnels.hosts == active.ingress.protectedHosts;
  assert proxy.policy.auth == "edge" && proxy.policy.csp == "upstream" && proxy.upstream.host == "domain";
  assert standby.ingress.protectedHosts == [] && standby.tunnels.hosts == [];
  assert !(standby.serviceRegistry.domains ? staff) && !(standby.ingress.declarations.http.proxies ? staff);
  assert standby.ingress.declarations.http.proxies.front == active.ingress.declarations.http.proxies.front;
  assert assembled.serviceRegistry.domainFor "manual" == assembled.publicDomains.manual.name;
  assert (assembled.withServiceRoles {reader = "proxy";}).publicDomains == standby.publicDomains;
  assert rejects (assemble (base // {declarations = base.declarations ++ base.declarations;})).ingress.declarations.http.proxies;
  assert rejects (assemble (base // {protectedServices.active.reader = ["public"];})).ingress.protectedHosts;
    pkgs.runCommand "protected-ingress-test" {} ''touch "$out"''
