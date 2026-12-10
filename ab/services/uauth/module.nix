{support}: {
  config,
  lib,
  pkgs,
  options,
  ...
}: let
  cfg = config.services.abird.uauth;
  privateIPv4 = support.privateIPv4Type;
  instanceType = lib.types.submodule {
    options = {
      publicOrigin = lib.mkOption {
        type = lib.types.str;
        description = "Exact HTTPS origin protected by this session authority.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 39130;
        description = "Private HTTP listener port; unique per instance.";
      };
      listenAddress = lib.mkOption {
        type = privateIPv4;
        default = "127.0.0.1";
        description = "Loopback or explicit private IPv4 address; no firewall rule is opened.";
      };
      trustedProxyIPs = lib.mkOption {
        type = lib.types.listOf privateIPv4;
        default = ["127.0.0.1"];
        description = "Exact private/loopback socket peers; forwarding headers never identify a proxy.";
      };
      package = lib.mkOption {
        type = lib.types.package;
        default = cfg.package;
        description = "uauth executable from the selected package set.";
      };
      secretFile = lib.mkOption {
        type = lib.types.str;
        description = "Runtime authentication secret file, outside the Nix store.";
      };
      databaseUrlFile = lib.mkOption {
        type = lib.types.str;
        description = "Runtime verified PostgreSQL URL file, outside the Nix store.";
      };
      proxySecretFile = lib.mkOption {
        type = lib.types.str;
        description = "Runtime 32+ character base64url/hex proxy secret file.";
      };
      nginxGroup = lib.mkOption {
        type = lib.types.str;
        default = cfg.nginxGroup;
        description = "Existing group allowed to read the runtime nginx credential include.";
      };
      providers = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule {
          options = {
            clientId = lib.mkOption {
              type = lib.types.str;
              description = "Registered provider client ID.";
            };
            clientSecretFile = lib.mkOption {
              type = lib.types.str;
              description = "Runtime provider client secret file, outside the Nix store.";
            };
          };
        });
        default = {};
        description = "Optional google/github registrations; account linking remains offline approval.";
      };
      adminUi = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "Optional immutable admin UI package; native admin API remains role restricted.";
      };
    };
  };
  runtimeSecret = support.isRuntimePath;
  prepare = pkgs.writeScript "uauth-nginx-credential" ''
    #!${pkgs.python3}/bin/python3
    import os
    import grp
    import tempfile
    from pathlib import Path

    secret = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "proxy-secret").read_text().rstrip("\r\n")
    if len(secret) < 32 or not all(c.isascii() and (c.isalnum() or c in "-_") for c in secret):
        raise SystemExit("invalid proxy credential")
    path = Path(os.environ["UAUTH_RUNTIME_DIR"]) / "nginx-proxy.conf"
    fd, temporary = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write('set $uauth_proxy_key "' + secret + '";\n')
        os.chown(temporary, 0, grp.getgrnam(os.environ["UAUTH_NGINX_GROUP"]).gr_gid)
        os.chmod(temporary, 0o640)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
  '';
in {
  options.services.abird.uauth = {
    package = lib.mkOption {
      type = lib.types.package;
      description = "Default executable package for configured uauth instances.";
    };
    nginxGroup = lib.mkOption {
      type = lib.types.str;
      description = "Default existing group for scoped nginx credential includes.";
    };
    identityFacts = lib.mkOption {
      type = lib.types.attrs;
      internal = true;
      readOnly = true;
      default =
        lib.mapAttrs (name: instance: {
          inherit (instance) publicOrigin listenAddress port;
          upstream = "${instance.listenAddress}:${toString instance.port}";
          credentialDirectory = "/run/uauth-${name}";
          unit = "uauth-${name}";
        })
        cfg.instances;
      description = "Resolved native authentication listener and credential scope; no secret values.";
    };
    instances = lib.mkOption {
      type = lib.types.attrsOf instanceType;
      default = {};
      description = "Explicit per-origin product authentication services; empty disables all instances.";
    };
  };

  config = lib.mkIf (cfg.instances != {}) {
    services.abird = lib.optionalAttrs (options ? services.abird.connections.reservedListeners) {
      connections.reservedListeners = map (instance: {inherit (instance) listenAddress port;}) (builtins.attrValues cfg.instances);
    };

    assertions =
      [
        {
          assertion = let
            instances = builtins.attrValues cfg.instances;
            addresses = map (instance: "${instance.listenAddress}:${toString instance.port}") instances;
            hosts = map (instance: support.httpsOriginHost instance.publicOrigin) instances;
          in
            builtins.length (lib.unique addresses)
            == builtins.length addresses
            && lib.allUnique hosts;
          message = "uauth instances require distinct listeners and public hostnames; browser cookies are not isolated by port.";
        }
      ]
      ++ lib.mapAttrsToList (name: instance: {
        assertion =
          builtins.match "[a-z][a-z0-9-]*" name
          != null
          && support.httpsOriginHost instance.publicOrigin != null
          && instance.port >= 1024
          && instance.trustedProxyIPs != []
          && lib.allUnique instance.trustedProxyIPs
          && builtins.match "[A-Za-z_][A-Za-z0-9_-]*" instance.nginxGroup != null
          && builtins.all (provider: builtins.elem provider ["google" "github"])
          (builtins.attrNames instance.providers)
          && builtins.all (provider: runtimeSecret provider.clientSecretFile)
          (builtins.attrValues instance.providers)
          && builtins.all runtimeSecret [
            instance.secretFile
            instance.databaseUrlFile
            instance.proxySecretFile
          ];
        message = "uauth ${name}: require a safe instance name, HTTPS origin, unprivileged port and runtime secrets.";
      })
      cfg.instances;

    systemd.tmpfiles.rules = lib.mapAttrsToList (name: instance: "d ${cfg.identityFacts.${name}.credentialDirectory} 0750 root ${instance.nginxGroup} - -") cfg.instances;

    systemd.services = lib.mapAttrs' (name: instance:
      lib.nameValuePair cfg.identityFacts.${name}.unit {
        description = "Product authentication for ${instance.publicOrigin}";
        wantedBy = ["multi-user.target"];
        after = ["network.target" "systemd-tmpfiles-setup.service"];
        unitConfig.StartLimitIntervalSec = 0;
        environment =
          {
            UAUTH_PUBLIC_ORIGIN = instance.publicOrigin;
            UAUTH_RUNTIME_DIR = cfg.identityFacts.${name}.credentialDirectory;
            UAUTH_NGINX_GROUP = instance.nginxGroup;
            UAUTH_LISTEN_ADDRESS = instance.listenAddress;
            UAUTH_TRUSTED_PROXY_IPS = lib.concatStringsSep "," instance.trustedProxyIPs;
            PORT = toString instance.port;
            BETTER_AUTH_SECRET_FILE = "%d/auth-secret";
            DATABASE_URL_FILE = "%d/database-url";
            UAUTH_PROXY_SECRET_FILE = "%d/proxy-secret";
          }
          // lib.foldlAttrs (environment: provider: registration:
            environment
            // {
              "${lib.toUpper provider}_CLIENT_ID" = registration.clientId;
              "${lib.toUpper provider}_CLIENT_SECRET_FILE" = "%d/${provider}-secret";
            }) {}
          instance.providers
          // lib.optionalAttrs (instance.adminUi != null) {
            UAUTH_ADMIN_DIR = toString instance.adminUi;
          };
        serviceConfig = {
          ExecStartPre = "+${prepare}";
          ExecStart = lib.getExe instance.package;
          DynamicUser = true;
          LoadCredential =
            [
              "auth-secret:${instance.secretFile}"
              "database-url:${instance.databaseUrlFile}"
              "proxy-secret:${instance.proxySecretFile}"
            ]
            ++ lib.mapAttrsToList (provider: registration: "${provider}-secret:${registration.clientSecretFile}") instance.providers;
          Restart = "on-failure";
          RestartSec = "5s";
          LimitCORE = 0;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          UMask = "0027";
        };
      })
    cfg.instances;
  };
}
