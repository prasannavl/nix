{pkgs}: let
  inherit (pkgs) lib;
  ab = (import ../../..).forPkgs {pkgs = pkgs;};
  inherit (ab.services) nginx websites analytics;
  servicesPath = ["services" "example"];
  stackName = "docs";
  maintenance = "docs-website-log-maintenance";
  root = pkgs.writeTextDir "index.html" "hello from the docs";
  mkBase = additionalSites:
    import (pkgs.path + "/nixos/lib/eval-config.nix") {
      pkgs = pkgs;
      system = pkgs.stdenv.hostPlatform.system;
      specialArgs = {ab = ab;};
      modules = [
        (ab.runtime.podman.nixos {})
        (websites.instances.module {servicesPath = servicesPath;})
        (analytics.instancesModule {servicesPath = servicesPath;})
        (analytics.adapters.goatcounter.module {inherit stackName servicesPath;})
        ({config, ...}: {
          imports = [
            (nginx.websitesModule {
              inherit additionalSites stackName servicesPath;
              instanceName = "front";
              runtime = ab.runtime.podman.projection.forInstance config stackName "front";
            })
          ];
          system.stateVersion = "26.05";
          boot.isContainer = true;
        })
      ];
    };
  base = mkBase {};
  runtimeConfig = {
    users.users.web = {
      isNormalUser = true;
      uid = 1200;
      group = "web";
    };
    users.groups.web.gid = 1200;
    services.podman-compose.docs = {
      user = "web";
      instances.front.exposedPorts.http.port = 8010;
    };
  };
  site = base.extendModules {
    modules = [
      runtimeConfig
      {
        services.example.websites.instances.manual = {
          static = root;
          origin = "https://docs.example.test";
        };
      }
    ];
  };
  attached =
    (site.extendModules {
      modules = [
        {
          services.example.websites.instances = {
            stats.collector = {
              adapter = "goatcounter";
              endpoint = {
                address = "10.20.0.3";
                port = 80;
              };
            };
            manual.analytics.pageviews.stats = {
              siteHost = "manual.goatcounter.localhost";
              apiKeyFile = "/run/credentials/manual-stats";
            };
          };
        }
      ];
    }).config;
  selected = "legacy.example.test";
  mixed =
    (mkBase {
      # An additional site may omit routes and restrict its eligible hosts.
      legacy =
        builtins.removeAttrs (nginx.mkStaticSite {
          rootPath = root;
          serverNames = [selected "alias.example.test"];
          telemetryMode = "metrics";
        }) ["routes"]
        // {telemetryHosts = [selected];};
      quiet = nginx.mkStaticSite {
        rootPath = root;
        serverNames = ["quiet.example.test"];
        routes = [
          {
            serverName = "mount.example.test";
            path = "/quiet";
          }
        ];
      };
    }).extendModules {
      modules = [
        runtimeConfig
        {
          services.vector-agent.hub = {
            logsAddress = "hub.example.test:6000";
            metricsAddress = "hub.example.test:6001";
            tls = {
              enable = true;
              caCertPath = "/run/credentials/ca";
              clientCertPath = "/run/credentials/cert";
              clientKeyPath = "/run/credentials/key";
            };
          };
        }
      ];
    };
  observed = mixed.config;
  fleet =
    (mixed.extendModules {
      modules = [
        {
          users.groups.fleet = {};
          users.users.fleet = {
            isSystemUser = true;
            group = "fleet";
          };
          services.vector-agent = {
            user = "fleet";
            group = "fleet";
          };
        }
      ];
    }).config;
  vectorUnit = cfg: cfg.systemd.services.vector.serviceConfig;
  excluded =
    (mixed.extendModules {
      modules = [{services.example.observability.nginx.excludeHosts = [selected];}];
    }).config;
  files = cfg: cfg.services.podman-compose.docs.instances.front.files;
  vhosts = cfg: (files cfg)."conf.d/srv-http-default.conf".text;
  pageLog = "/var/log/docs/front/manual.analytics.jsonl";
  reader = "docs-goatcounter-import-manual.stats";
  maintenanceOff = cfg: !builtins.hasAttr maintenance cfg.systemd.user.timers;
  valid = cfg: let
    failures = lib.filter (check: !check.assertion) cfg.assertions;
  in
    lib.assertMsg (failures == []) (lib.concatMapStringsSep "\n" (c: c.message) failures);
in
  assert builtins.all valid [base.config site.config attached observed fleet excluded];
  assert base.config.services.podman-compose == {};
  assert base.config.services.example.websites.enabledSites == {};
  assert maintenanceOff base.config && !base.config.services.vector-agent.enable;
  assert lib.hasInfix "server_name docs.example.test;" (vhosts site.config);
  assert lib.hasInfix (builtins.unsafeDiscardStringContext "${root}:/srv/manual:ro") (files site.config)."compose.override.yml".text;
  assert maintenanceOff site.config && site.config.services.example.websites.pageLogFiles == {};
  assert !(lib.hasInfix ".analytics.jsonl" (vhosts site.config));
  assert lib.hasInfix "access_log /var/log/nginx/manual.analytics.jsonl static_analytics" (vhosts attached);
  assert builtins.elem "f ${pageLog} 0640 web web -" attached.systemd.tmpfiles.rules;
  assert observed.services.example.observability.nginx.requestsActive && observed.services.vector-agent.enable;
  assert (vectorUnit observed).User == "web" && (vectorUnit observed).Group == "web";
  assert (vectorUnit fleet).User == "fleet" && (vectorUnit fleet).Group == "fleet";
  assert !(builtins.elem "web" (lib.splitString " " (toString ((vectorUnit fleet).SupplementaryGroups or []))));
  assert lib.count (line: lib.hasInfix "request-telemetry.jsonl request_metrics" line) (lib.splitString "\n" (vhosts observed)) == 1;
  assert !(lib.hasInfix "request-telemetry.jsonl request_telemetry" (vhosts observed));
  assert !excluded.services.example.observability.nginx.requestsActive && !excluded.services.vector-agent.enable;
  assert !(lib.hasInfix "request-telemetry.jsonl" (vhosts excluded));
  assert attached.services.example.connections.pageConsumers.${reader}.settings.logFile == pageLog;
  assert attached.systemd.user.timers.${reader}.timerConfig.Unit == "${reader}.service";
  assert attached.systemd.user.timers.${maintenance}.timerConfig.Unit == "${maintenance}.service";
  assert !attached.services.example.goatcounter.enable && !attached.services.vector-agent.enable;
    pkgs.runCommand "nginx-websites-module-test" {nativeBuildInputs = [pkgs.jq];} ''
      # Read the exact config passed to the generated maintenance unit.
      set -- ${attached.systemd.user.services.${maintenance}.serviceConfig.ExecStart}
      test "$3" = --config
      jq -e --arg reader ${reader} --arg log ${pageLog} '
        .logs["page-manual"].path == $log and .logs["page-manual"].durable
        and .consumers[$reader].settings.logFile == $log
        and (.reopen[1:] == ["reopen-logs", "--runtime-user", "web", "--runtime-uid", "1200",
          "--service-unit", "docs-front.service", "--compose-working-dir", "/var/lib/podman-docs/front",
          "--compose-service", "nginx"])
      ' "$4" > /dev/null
      touch "$out"
    ''
