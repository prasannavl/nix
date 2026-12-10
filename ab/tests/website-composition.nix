# Compose the shared modules under another namespace, without an Abird stack.
{
  lib,
  pkgs,
  shared,
}: let
  inherit (shared) analytics websites;
  servicesPath = ["docs"];
  origin = "https://docs.example.test";
  siteHost = "docs.goatcounter.localhost";
  private = lib.evalModules {
    modules = [
      (websites.instances.module {
        servicesPath = servicesPath;
        unitName = name: name;
      })
      (analytics.instancesModule {servicesPath = servicesPath;})
      {
        options = {
          assertions = lib.mkOption {type = lib.types.listOf lib.types.attrs;};
          systemd.services = lib.mkOption {type = lib.types.attrs;};
        };
        config.docs.websites.instances.worker = {
          api = pkgs.ripgrep;
          origin = origin;
          port = 3001;
        };
      }
    ];
  };
  fixture =
    (private.extendModules {
      modules = [
        (analytics.adapters.goatcounter.module {
          inherit servicesPath;
          stackName = "docs";
        })
        ({config, ...}: {
          imports = [
            (websites.module {
              optionPath = servicesPath ++ ["websites"];
              httpServices = config.docs.connections.http;
            })
          ];
          options = {
            systemd.user = lib.mkOption {type = lib.types.attrs;};
            services.podman-compose.docs = lib.mkOption {type = lib.types.attrs;};
          };
          config = {
            services.podman-compose.docs.user = "docs";
            docs.websites = {
              instances = {
                docs = {
                  static = pkgs.emptyDirectory;
                  origin = origin;
                  analytics.pageviews.stats = {
                    inherit siteHost;
                    apiKeyFile = "/run/credentials/docs-stats";
                  };
                };
                search = {
                  api = pkgs.ripgrep;
                  origin = origin;
                  publish.exact = ["/search"];
                };
                archive = websites.instances.mk {static = pkgs.emptyDirectory;};
                stats.collector = {
                  adapter = "goatcounter";
                  endpoint = {
                    address = "10.20.0.3";
                    port = 80;
                  };
                };
              };
              providers.identity.staff.upstream = "127.0.0.1:4180";
              policies.staff.identity = "staff";
              sites.docs.access.policy = "staff";
              logDirectory = "/var/log/docs";
            };
          };
        })
      ];
    }).config;
  inherit (fixture.docs.websites) projection signalInventory;
  inherit (fixture.systemd) services;
in
  assert lib.all (check: check.assertion) private.config.assertions;
  assert builtins.attrNames private.config.systemd.services == ["worker"];
  assert lib.all (check: check.assertion) fixture.assertions;
  assert builtins.attrNames projection.staticSites == ["docs"];
  assert projection.staticSites.docs.authRequest.upstream == "127.0.0.1:4180";
  assert builtins.attrNames services == ["search" "worker"];
  assert services.worker.serviceConfig.ExecStart == lib.getExe pkgs.ripgrep;
  assert services.search.serviceConfig.ExecStart == lib.getExe pkgs.ripgrep;
  assert services.search.environment
  == {
    HOST = "127.0.0.1";
    PORT = "3000";
    SITE_ORIGIN = origin;
  };
  assert (builtins.head (builtins.attrValues projection.nginxRoutes)).upstreams == ["127.0.0.1:3000"];
  assert !fixture.docs.goatcounter.enable && signalInventory.docs.pageLog;
  assert (builtins.head signalInventory.docs.feeds).dataset == siteHost;
  assert fixture.systemd.user.services."docs-goatcounter-import-docs.stats".serviceConfig.StateDirectory == "docs/goatcounter/docs.stats"; true
