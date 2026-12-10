{pkgs}: let
  lib = pkgs.lib;
  isolate = name:
    builtins.path {
      path = ../. + "/${name}";
      name = "ab-${name}-extraction-test";
    };
  core = import (isolate "core");
  stack = import (isolate "stack") {inherit core;};
  services = import (isolate "services") {inherit core;};
  system = import (isolate "system") {inherit core;};
  shared = services.mk {inherit pkgs;};
  websites = shared.websites;
  # Real typed declarations against isolated core/services trees, no Z facts.
  hosting =
    (lib.evalModules {
      modules = [
        ({config, ...}: let
          model = websites.resolve {
            settings = config.hosting;
          };
        in {
          options = {
            hosting =
              websites.options
              // {
                sites = lib.mkOption {
                  type = lib.types.attrsOf (lib.types.submodule {options = websites.siteOptions;});
                };
              };
            result = lib.mkOption {type = lib.types.attrs;};
          };
          config.hosting = {
            providers.identity.staff.upstream = "10.20.0.2:4180";
            policies.staff.identity = "staff";
            providers.backends.reports.upstreams = ["10.20.0.3:8000"];
            sites.docs = {
              origin = "https://docs.example.test";
              root = pkgs.emptyDirectory;
              access.policy = "staff";
              index = "start.html";
              singlePageApp = true;
              routes."/reports".backend = "reports";
            };
          };
          config.result = model.projection // {inherit (model) assertions;};
        })
      ];
    }).config.result;
  sources.docs = {
    origin = "https://docs.example.test";
    hostname = "docs.example.test";
    pageview = true;
  };
  eventSources.fixture-app = {
    protocol = 1;
    transport = "node-diagnostics";
    unit = "fixture-app";
    origin = "https://docs.example.test";
  };
  localCollector = {
    enable = false;
    address = null;
    port = null;
  };
  analytics =
    (lib.evalModules {
      modules = [
        ({config, ...}: let
          feeds = shared.analytics.resolveEvents {
            adapter = "umami";
            bindings = config.events;
            inherit sources eventSources;
            local = localCollector;
            endpoints.remote = {
              address = "10.20.0.3";
              port = 80;
            };
          };
        in {
          options = {
            events = lib.mkOption {type = lib.types.attrsOf (lib.types.submodule {options = feeds.options;});};
            result = lib.mkOption {type = lib.types.attrs;};
          };
          config.events.product = {
            service = "fixture-app";
            website = "docs";
            instance = "remote";
            websiteId = "01234567-89ab-cdef-0123-456789abcdef";
          };
          config.result = {inherit (feeds) assertions preloads;};
        })
      ];
    }).config.result;
  importSettings = {
    adapter = "umami";
    imports."pageview.remote" = {
      website = "docs";
      logFile = null;
      address = "10.20.0.3";
      port = 80;
      websiteId = "01234567-89ab-cdef-0123-456789abcdef";
      hostname = null;
      interval = "30s";
    };
    inherit sources;
    logFiles.docs = "/var/log/fixture/docs.jsonl";
    local = localCollector;
    user = "fixture";
  };
  imports = shared.analytics.resolveImports importSettings;
  scopedImports = shared.analytics.resolveImports (importSettings // {namespace = "fixture.team";});
  scopedReader = scopedImports.services."fixture.team-umami-import-pageview.remote";
  maintenanceFor = overrides:
    shared.analytics.maintenance ({
        user = "fixture";
        group = "fixture";
        logs = {};
        reopen = [];
        consumers = imports.consumerFacts;
        metricsDirectory = "/var/lib/fixture/metrics";
      }
      // overrides);
  scopedMaintenance = maintenanceFor {
    namespace = "fixture.team";
    consumers = scopedImports.consumerFacts;
  };
  scopedJob = scopedMaintenance.systemd.user.services."fixture.team-website-log-maintenance";
  foreignMaintenance = maintenanceFor {
    namespace = "fixtureXteam";
    consumers = scopedImports.consumerFacts;
  };
  invalidLog = shared.analytics.resolveImports (importSettings // {logFiles.docs = "/nix/store";});
  obs = shared.observability;
  hub = obs.vectorHub.settings {
    ingressTls = {
      enabled = true;
      ca_file = "/run/fixture/ca.crt";
      crt_file = "/run/fixture/server.crt";
      key_file = "/run/fixture/server.key";
      verify_certificate = true;
    };
    victoria = {
      logs = "https://storage.example.test:9428";
      metrics = "https://storage.example.test:8428";
      traces = "https://storage.example.test:10428";
    };
    victoriaTls = {
      ca_file = "/run/fixture/ca.crt";
      verify_certificate = true;
      verify_hostname = true;
    };
    nats = {
      url = "nats://events.example.test:4222";
      subjects = {
        logs = "fixture.logs";
        metrics = "fixture.metrics";
        traces = "fixture.traces";
      };
    };
    listenAddresses = {
      logs = "0.0.0.0:6000";
      metrics = "0.0.0.0:7001";
      traces = "0.0.0.0:6002";
    };
  };
  nginxAgent = obs.nginxAgent {
    exporter = shared.nginx.nginxExporterConfig {httpPort = 8080;};
    logPath = "/var/log/fixture/request-telemetry.jsonl";
    boundary = "origin";
    user = "fixture";
    group = "fixture";
  };
  dashboard = obs.dashboards.websiteRequests {
    uid = "fixture-requests";
    datasource = {
      type = "prometheus";
      uid = "fixture-prometheus";
    };
    defaultBoundary = "origin";
  };
  adapter = services.modules.abirdHostAgentNixosAdapter {
    inherit lib;
    config._ab.nixos.registeredUnits = [];
  };
  family = stack.config.family {
    accountData = {
      rawUserdata = {};
      rawGroupData = {};
    };
    defaults = {
      org = "test";
      identitySuffix = "example.test";
      fabric.addressBases.ipv4 = "10.10";
      secrets.directory = "/fixture/secrets";
      secrets.labelRoot = "fixture/secrets";
    };
    stackDefinitions = {};
    registryFor = _: {};
  };
  fabric = stack.fabric.projection {
    inherit lib;
    projection = {
      access.web = {
        from.fabric = "test";
        to = {
          fabric = "test";
          endpoint = "web";
        };
        tcp = [80];
      };
      addressBases.ipv4 = "10.10";
      endpoints.web = 10;
      fabrics.test = 1;
    };
  };
  phase = stack.phase.projection {inherit lib;};
  persistence = profile: profiles:
    system.installer.persistence {
      installerName = "probe";
      repoSource = ./.;
      installerUsers.alice = {
        enable = true;
        inherit profile;
      };
      userProfiles = profiles;
    } {
      inherit lib pkgs;
      inputs.home-manager.nixosModules.home-manager = {};
      utils.escapeSystemdPath = value: value;
    };
  validProfile = {users.users.alice.description = "profile-selected";};
  rejects = value: !(builtins.tryEval (builtins.deepSeq value true)).success;
in
  assert shared.support.isRuntimePath "/run/credentials/key";
  assert !shared.support.isRuntimePath "/nix/store" && !shared.support.isRuntimePath "/run/../secret";
  assert !shared.support.isRuntimePath (toString pkgs.emptyDirectory);
  assert shared.support.httpsOriginHost "https://docs.example.test:8443" == "docs.example.test";
  assert shared.support.httpsOriginHost "https://docs.example.test:65536" == null;
  assert shared.support.httpsOriginHost "https://docs.example.test/path" == null;
  assert builtins.all (origin: shared.support.httpsOriginHost origin == null) [
    "https://Docs.example.test"
    "https://docs.example.test:443"
    "https://docs..test"
    "https://127.1"
    "https://01.2.3.4"
  ];
  assert shared.support.privateIPv4Type.check "172.16.0.1" && !shared.support.privateIPv4Type.check "172.32.0.1";
  assert import ./website-composition.nix {inherit lib pkgs shared;};
  assert lib.all (check: check.assertion) hosting.assertions;
  assert hosting.staticSites.docs.singlePageApp && hosting.staticSites.docs.index == "start.html";
  assert hosting.staticSites.docs.authRequest.upstream == "10.20.0.2:4180";
  assert builtins.length (builtins.attrNames hosting.nginxRoutes) == 1;
  assert lib.all (check: check.assertion) analytics.assertions;
  assert builtins.attrNames analytics.preloads == ["fixture-app"];
  assert imports.requestedSources == ["docs"] && lib.all (check: check.assertion) imports.assertions;
  assert invalidLog.requestedSources == ["docs"];
  assert invalidLog.services == {} && !lib.all (check: check.assertion) invalidLog.assertions;
  assert imports.services."abird-umami-import-pageview.remote".unitConfig.ConditionUser == "fixture";
  assert imports.services."abird-umami-import-pageview.remote".serviceConfig.StateDirectory == "abird/umami/pageview.remote";
  assert scopedReader.serviceConfig.StateDirectory == "fixture.team/umami/pageview.remote";
  assert (maintenanceFor {}).systemd.user.services.website-log-maintenance.serviceConfig.StateDirectory == "abird/website-log-maintenance";
  assert scopedJob.environment.PYTHONPATH == scopedReader.environment.PYTHONPATH;
  assert lib.all (check: check.assertion) scopedMaintenance.assertions;
  assert !lib.all (check: check.assertion) foreignMaintenance.assertions;
  assert rejects (builtins.attrNames (shared.analytics.resolveImports (importSettings // {namespace = "../other";})).services);
  assert rejects (builtins.attrNames (maintenanceFor {namespace = "bad/name";}).systemd);
  assert builtins.isFunction shared.uauth.module;
  assert hub.sources.metrics_src.address == "0.0.0.0:7001" && hub.sources.metrics_src.tls.verify_certificate;
  assert hub.sinks.victoriatraces.protocol.tls.verify_hostname;
  assert hub.sinks.nats_logs.subject == "fixture.logs";
  assert nginxAgent.services.prometheus.exporters.nginx.scrapeUri == "http://127.0.0.1:8080/nginx_status";
  assert nginxAgent.services.vector-agent.nginxRequests.boundary == "origin";
  assert nginxAgent.systemd.tmpfiles.rules == ["f /var/log/fixture/request-telemetry.jsonl 0640 fixture fixture -"];
  assert dashboard.uid == "fixture-requests" && (builtins.head dashboard.templating.list).current.value == "origin";
  assert (builtins.head dashboard.panels).datasource.uid == "fixture-prometheus";
  assert builtins.deepSeq adapter.imports true;
  assert adapter.config.services.abird-host-agent.services == {};
  assert family.stacks == {};
  assert fabric.forwardRules
  == [
    {
      from = "test";
      to = "test";
      destination = "10.10.1.10";
      tcpPorts = [80];
    }
  ];
  assert phase.documents == [];
  assert builtins.elem validProfile (persistence "core" {alice.core = validProfile;}).imports;
  assert rejects (persistence "typo" {alice.core = validProfile;}).imports;
  assert builtins.length (persistence null {alice.core = validProfile;}).imports == 2;
  assert builtins.length (persistence "core" {}).imports == 2;
    pkgs.runCommand "ab-component-extraction-test" {inherit (scopedReader.environment) PYTHONPATH;} ''
      test "$(ls -A "$PYTHONPATH")" = log_reader.py
      ${scopedReader.serviceConfig.ExecStart} --help >/dev/null
      ${scopedJob.serviceConfig.ExecStart} --help >/dev/null
      touch "$out"
    ''
