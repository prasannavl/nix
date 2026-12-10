{pkgs}: let
  sources = import ./isolated-sources.nix;
  system = pkgs.stdenv.hostPlatform.system;
  coreSource = sources.component "core";
  servicesSource = sources.component "services";
  fixtureSource = sources.fixture "external-services";

  fixture = import fixtureSource {
    abCoreSource = coreSource;
    abServicesSource = servicesSource;
    nixpkgsPath = pkgs.path;
    inherit system;
  };

  # Exercise the public constructors with caller-supplied CLI packages; never run the helpers.
  inherit (fixture.ab.services) analytics kanidm observability stalwart support websites;
  kanidmProbe = kanidm.mkApplyScript {
    name = "kanidm-probe";
    kanidmPackage = fixture.pkgs.hello;
    url = "https://auth.example.test";
  };
  stalwartArgs = {
    name = "stalwart-probe";
    cliPackage = fixture.pkgs.hello;
    configHostPath = "/fixture/config.json";
    dataDir = "/fixture/data";
    image = "fixture/stalwart:unused";
    planHostPath = "/fixture/plan.json";
  };
  stalwartProbes = [
    (stalwart.mkApplyScript stalwartArgs) # default Podman
    (stalwart.mkApplyScript (stalwartArgs
      // {
        runtime = "systemd";
        serviceName = "stalwart-probe.service";
      }))
  ];

  machineConfig = fixture.machineIdSystem.config;
  stateDir = machineConfig.services.machine-id.stateDir;
  machineIdUnit = machineConfig.systemd.services.machine-id-runtime-hostname;
  nginxConfigFile = pkgs.writeText "external-services-nginx.conf" fixture.nginxConfig;
in
  assert fixture.core.name == "ab-core";
  assert fixture.servicesComponent.name == "ab-services";
  assert fixture.servicesComponent.dependencies
  == {
    required = ["core"];
    optional = [];
  };
  assert builtins.attrNames analytics == ["adapters" "checks" "dashboardIndex" "endpoint" "instancesModule" "maintenance" "namedEndpoints" "options" "resolveEvents" "resolveImports" "resolveInstances" "resolveWebsiteAttachments"];
  assert builtins.attrNames websites == ["aliasesFor" "backendOptions" "connectionsModule" "instances" "module" "options" "requestBindings" "resolve" "routeOptions" "siteOptions"];
  assert builtins.attrNames websites.instances == ["mk" "module" "options" "resolve" "select" "serve"];
  assert builtins.attrNames observability == ["dashboards" "nginxAgent" "vectorAgent" "vectorHub"];
  assert builtins.attrNames observability.vectorHub == ["settings"];
  assert builtins.attrNames observability.dashboards == ["websiteRequests"];
  assert builtins.attrNames fixture.ab.services.postgres == ["compile" "mkReconciler"];
  assert builtins.attrNames fixture.ab.services.uauth == ["check" "module"];
  assert !(fixture.ab.services.nginx ? hosting);
  assert builtins.attrNames support == ["httpsOrigin" "httpsOriginHost" "isLoopbackUpstream" "isRuntimePath" "parseIpAddress" "parseUpstreamHost" "privateIPv4Type" "userService" "validUpstream"];
  assert support.parseUpstreamHost "[FD00::0001]:8080" == "fd00:0:0:0:0:0:0:1";
  assert support.parseUpstreamHost "[::1]:65536" == null;
  assert support.parseIpAddress "::ffff:127.0.0.1" == "0:0:0:0:0:ffff:7f00:1";
  assert builtins.all (ip: support.parseIpAddress ip == null) ["127.1" "fe80::1%eth0" "::ffff:999.0.0.1"];
  assert !support.validUpstream "[::ffff:0.0.0.0]:80";
  assert fixture.ab ? services;
  assert !(fixture.ab ? runtime);
  assert !(fixture.ab ? repo);
  assert !(builtins.hasAttr "abird-host-agent" fixture.pkgs);
  assert (builtins.functionArgs kanidm.mkApplyScript).kanidmPackage == false;
  assert (builtins.functionArgs stalwart.mkApplyScript).cliPackage == false;
  assert fixture.pkgs.lib.hasSuffix "/bin/kanidm-probe" (fixture.pkgs.lib.getExe kanidmProbe);
  assert builtins.all (probe: fixture.pkgs.lib.hasSuffix "/bin/stalwart-probe" (fixture.pkgs.lib.getExe probe)) stalwartProbes;
  # Exercise a custom directory without freezing the fixture's spelling.
  assert stateDir != fixture.machineIdSystem.options.services.machine-id.stateDir.default;
  assert builtins.elem
  "d ${stateDir} 0700 root root -"
  machineConfig.systemd.tmpfiles.rules;
  assert builtins.all
  (key: !(fixture.pkgs.lib.hasPrefix "${stateDir}/" key.path))
  machineConfig.services.openssh.hostKeys;
  assert machineIdUnit.wantedBy
  == [
    "multi-user.target"
    "sysinit-reactivation.target"
  ];
  assert machineIdUnit.before == ["tailscaled.service"];
  assert fixture.nginxIngress.http.proxies.api.serverNames == ["api.example.test"];
  assert fixture.nginxIngress.http.proxies.api.rateLimit == null;
  assert fixture.pkgs.lib.hasInfix "server_name api.example.test;" fixture.nginxConfig;
  assert fixture.pkgs.lib.hasInfix "server 127.0.0.1:18080;" fixture.nginxConfig;
    pkgs.runCommand "abird-external-services-fixture" {
      nativeBuildInputs = [pkgs.ripgrep];
    } ''
      set -euo pipefail

      grep -F 'server_name api.example.test;' ${nginxConfigFile}
      grep -F 'server 127.0.0.1:18080;' ${nginxConfigFile}

      bash ${./audit-component-source.sh} ${servicesSource}

      bash ${./audit-fixture-source.sh} 'ab/(runtime|repo|stack)|hosts/|config/|lib/flake|overlays/|pkgs/' ${fixtureSource}

      touch "$out"
    ''
