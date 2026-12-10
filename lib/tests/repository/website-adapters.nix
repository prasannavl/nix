{pkgs}: let
  inherit (pkgs) lib;
  ab = (import ../../../ab).forPkgs {pkgs = pkgs;};
  inherit (ab.services) analytics nginx websites;
  servicesPath = ["services" "example"];
  stackName = "docs";
  origin = "https://notes.example.test";
  app = adapter:
    pkgs.writeShellApplication {
      name = "notes-api";
      text = ''exit 0'';
      passthru = {
        websiteDatabase = adapter.serviceBinding;
        websiteEvents.out = {
          protocol = 1;
          transport = "node-diagnostics";
          runtime = "bun";
        };
      };
    };
  dataset.websiteId = "00000000-0000-4000-8000-000000000001";
  base = import (pkgs.path + "/nixos/lib/eval-config.nix") {
    system = pkgs.stdenv.hostPlatform.system;
    pkgs = pkgs;
    specialArgs = {ab = ab;};
    modules = [
      (ab.runtime.podman.nixos {})
      (websites.instances.module {servicesPath = servicesPath;})
      (analytics.instancesModule {servicesPath = servicesPath;})
      (analytics.adapters.umami.module {
        inherit servicesPath stackName;
        databaseUrlFile = "/run/fixture/collector-url";
        appSecretFile = "/run/fixture/collector-token";
      })
      ({config, ...}: {
        imports = [
          (nginx.websitesModule {
            inherit servicesPath stackName;
            runtime = ab.runtime.podman.projection.forInstance config stackName "nginx";
          })
        ];
        system.stateVersion = "26.05";
        boot.isContainer = true;
        users.users.web = {
          isNormalUser = true;
          uid = 1200;
          group = "web";
        };
        users.groups.web.gid = 1200;
        services.podman-compose.docs.user = "web";
        services.example.websites.instances = {
          site = websites.instances.mk {
            static = pkgs.emptyDirectory;
            origin = origin;
          };
          api = websites.instances.mk {
            origin = origin;
            api = app (ab.platform.db.bunSqlite {});
            listenAddress = "10.10.2.3";
            port = 8081;
          };
        };
      })
    ];
  };
  eval = settings: (base.extendModules {modules = [settings];}).config;
  enabled.services.podman-compose.docs.instances.nginx.exposedPorts.http.port = 8010;
  enabled.services.example.websites.instances = {
    site = {
      enable = true;
      analytics.pageviews.remote = dataset;
    };
    api = {
      enable = true;
      publish.exact = ["/api/notes"];
      analytics.events.remote = dataset;
    };
    remote.collector = {
      adapter = "umami";
      endpoint = {
        address = "10.10.2.4";
        port = 8100;
      };
    };
  };
  served = eval enabled;
  unit = served.systemd.services.website-api;
  web = served.services.example.websites;
  remote = served.services.example.umami;
  pg = changes:
    eval (lib.recursiveUpdate enabled {
      services.example.websites.instances.api = {api = app (ab.platform.db.bunPostgres {});} // changes;
    });
  pgConfig = pg {databaseUrlFile = "/run/fixture/api-url";};
  pgUnit = pgConfig.systemd.services.website-api;
  local = eval {
    services.example.websites.instances.stats.collector.adapter = "umami";
    services.podman-compose.docs.instances.umami.serviceName = "local-stats";
  };
  collector = local.services.podman-compose.docs.instances.umami;
  valid = cfg: let
    failed = lib.filter (c: !c.assertion) cfg.assertions;
  in
    lib.assertMsg (failed == []) (lib.concatMapStringsSep "\n" (c: c.message) failed);
  rejects = cfg: text: lib.any (c: !c.assertion && lib.hasInfix text c.message) cfg.assertions;
in
  assert valid base.config && !(base.config.systemd.services ? website-api);
  assert base.config.services.example.websites.enabledSites == {};
  assert valid served && !remote.enable;
  assert web.sites.site.routes."/api/notes".service == "api";
  assert builtins.elem "10.10.2.3:8081" (builtins.head (builtins.attrValues web.projection.nginxRoutes)).upstreams;
  assert lib.sort builtins.lessThan (map (f: f.signal) web.signalInventory.site.feeds) == ["events" "pageview"];
  assert lib.hasPrefix "--preload=" unit.environment.BUN_OPTIONS;
  assert unit.serviceConfig.LoadCredential == [] && !(unit.environment ? DATABASE_URL_FILE);
  assert unit.serviceConfig.StateDirectoryMode == "0700";
  assert unit.environment.SQLITE_PATH == "/var/lib/${unit.serviceConfig.StateDirectory}/database.sqlite";
  assert rejects (eval (lib.recursiveUpdate enabled {services.example.websites.instances.api.databaseUrlFile = "/run/fixture/old-url";})) "sqliteFile";
  assert rejects (pg {}) "urlFile";
  assert valid pgConfig;
  assert pgUnit.serviceConfig.LoadCredential == ["database-url:/run/fixture/api-url"] && pgUnit.environment.DATABASE_URL_FILE == "%d/database-url";
  assert !(pgUnit.environment ? SQLITE_PATH);
  assert valid local && local.services.example.umami.enable;
  assert local.services.example.websites.enabledSites == {};
  assert collector.fileSecrets.databaseUrl.file == "/run/fixture/collector-url";
  assert (ab.runtime.podman.projection.forInstance local stackName "umami").name == "local-stats";
    pkgs.runCommand "website-adapters-test" {} ''touch "$out"''
