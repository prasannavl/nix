{
  pkgs,
  support,
}: let
  lib = pkgs.lib;
  evaluate = instances:
    (lib.evalModules {
      specialArgs.pkgs = pkgs;
      modules = [
        (import ../module.nix {inherit support;})
        {
          options = {
            assertions = lib.mkOption {
              type = lib.types.listOf lib.types.unspecified;
              default = [];
            };
            systemd.services = lib.mkOption {
              type = lib.types.attrs;
              default = {};
            };
            systemd.tmpfiles.rules = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
            };
          };
          config.services.abird.uauth = {
            package = pkgs.hello;
            nginxGroup = "fixture-nginx";
            instances = instances;
          };
        }
      ];
    }).config;
  valid = config: lib.all (item: item.assertion) config.assertions;
  fixture = {
    publicOrigin = "https://customers.example.org";
    secretFile = "/run/credentials/auth";
    databaseUrlFile = "/run/credentials/database";
    proxySecretFile = "/run/credentials/proxy";
  };
  disabled = evaluate {};
  loopback = evaluate {docs = fixture;};
  enabled = evaluate {
    docs =
      fixture
      // {
        listenAddress = "10.20.0.3";
        trustedProxyIPs = ["10.20.0.4" "127.0.0.1"];
        providers.google = {
          clientId = "fixture.apps.example.org";
          clientSecretFile = "/run/credentials/google";
        };
      };
  };
  unit = enabled.systemd.services.uauth-docs;
  pair = evaluate {
    docs = fixture;
    staff =
      fixture
      // {
        publicOrigin = "https://staff.example.org";
        port = 39131;
        proxySecretFile = "/run/credentials/staff-proxy";
      };
  };
  badSecret = evaluate {docs = fixture // {secretFile = "/nix/store/secret";};};
  badProvider = evaluate {
    docs =
      fixture
      // {
        providers.unknown = {
          clientId = "fixture";
          clientSecretFile = "/run/key";
        };
      };
  };
  duplicateOrigin = evaluate {
    docs = fixture;
    other = fixture // {port = 39131;};
  };
  duplicateListener = evaluate {
    docs = fixture;
    other = fixture // {publicOrigin = "https://other.example.org";};
  };
  invalidIP = settings:
    !(builtins.tryEval (builtins.deepSeq (evaluate {docs = fixture // settings;}).systemd.services true)).success;
in
  assert disabled.systemd.services == {};
  assert disabled.services.abird.uauth.identityFacts == {};
  assert enabled.services.abird.uauth.identityFacts.docs.upstream == "10.20.0.3:39130";
  assert enabled.services.abird.uauth.identityFacts.docs.credentialDirectory == unit.environment.UAUTH_RUNTIME_DIR;
  assert disabled.systemd.tmpfiles.rules == [];
  assert valid loopback && valid enabled;
  assert loopback.systemd.services.uauth-docs.environment.UAUTH_LISTEN_ADDRESS == "127.0.0.1";
  assert loopback.systemd.services.uauth-docs.environment.UAUTH_TRUSTED_PROXY_IPS == "127.0.0.1";
  assert !valid badSecret && !valid badProvider;
  assert !valid duplicateOrigin && !valid duplicateListener;
  assert !valid (evaluate {
    docs = fixture;
    other =
      fixture
      // {
        port = 39131;
        publicOrigin = fixture.publicOrigin + ":8443";
      };
  });
  assert invalidIP {listenAddress = "0.0.0.0";};
  assert invalidIP {listenAddress = "203.0.113.1";};
  assert invalidIP {trustedProxyIPs = ["127.0.0.1" "0.0.0.0"];};
  assert !valid (evaluate {docs = fixture // {trustedProxyIPs = [];};});
  assert unit.environment.UAUTH_PUBLIC_ORIGIN == fixture.publicOrigin;
  assert unit.environment.UAUTH_LISTEN_ADDRESS == "10.20.0.3";
  assert unit.environment.UAUTH_TRUSTED_PROXY_IPS == "10.20.0.4,127.0.0.1";
  assert unit.environment.BETTER_AUTH_SECRET_FILE == "%d/auth-secret";
  assert unit.environment.DATABASE_URL_FILE == "%d/database-url";
  assert unit.environment.UAUTH_PROXY_SECRET_FILE == "%d/proxy-secret";
  assert unit.environment.GOOGLE_CLIENT_SECRET_FILE == "%d/google-secret";
  assert !(unit.environment ? BETTER_AUTH_SECRET);
  assert !(unit.environment ? DATABASE_URL);
  assert !(unit.environment ? UAUTH_PROXY_SECRET);
  assert !(unit.environment ? GOOGLE_CLIENT_SECRET);
  assert unit.serviceConfig.LoadCredential
  == [
    "auth-secret:/run/credentials/auth"
    "database-url:/run/credentials/database"
    "proxy-secret:/run/credentials/proxy"
    "google-secret:/run/credentials/google"
  ];
  assert unit.serviceConfig.ExecStart == lib.getExe pkgs.hello;
  assert lib.hasPrefix "+" unit.serviceConfig.ExecStartPre;
  assert valid pair;
  assert lib.all (svc: let
    c = svc.serviceConfig;
  in
    c.DynamicUser && !(c ? User) && !(c ? Group) && !(c ? SupplementaryGroups) && !(c ? ReadWritePaths))
  (builtins.attrValues pair.systemd.services);
  assert builtins.elem "proxy-secret:/run/credentials/staff-proxy" pair.systemd.services.uauth-staff.serviceConfig.LoadCredential;
  assert !(unit.serviceConfig ? RuntimeDirectory);
  assert enabled.systemd.tmpfiles.rules == ["d /run/uauth-docs 0750 root fixture-nginx - -"];
  assert unit.after == ["network.target" "systemd-tmpfiles-setup.service"];
  assert !(unit ? wants);
  assert unit.unitConfig.StartLimitIntervalSec == 0;
  assert unit.serviceConfig.RestartSec == "5s";
  assert unit.serviceConfig.LimitCORE == 0; true
