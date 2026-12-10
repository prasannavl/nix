{
  lib,
  support,
  collectorModule,
}: {
  stackName,
  servicesPath ? ["services" stackName],
  port ? 8080,
  stateDir ? "/var/lib/goatcounter",
  ownerSite ? "goatcounter.localhost",
}: {
  config,
  pkgs,
  ...
}: let
  cfg = lib.getAttrFromPath (servicesPath ++ ["goatcounter"]) config;
  http = config.services.podman-compose.${stackName}.instances.goatcounter.exposedPorts.http;
  managed = cfg.reconcile;
  sites = builtins.attrValues managed.sites;
  runtimeFile = description:
    lib.mkOption {
      type = lib.types.addCheck lib.types.str support.isRuntimePath;
      description = description;
    };
  managedConfig = pkgs.writeText "goatcounter-reconcile.json" (builtins.toJSON {
    inherit (managed) adminEmail passwordFile sites collectLanguage;
    ownerSite = http.upstreamHost;
    database = "${stateDir}/goatcounter.sqlite3";
  });
  python = pkgs.python3.withPackages (p: [p.bcrypt]);
  imageCommand = ''image="$("${lib.getExe pkgs.yq-go}" -er '.services.goatcounter.image' compose.yml)"'';
in {
  imports = [
    (collectorModule {
      inherit stackName servicesPath;
      adapter = "goatcounter";
    })
  ];

  options = lib.setAttrByPath (servicesPath ++ ["goatcounter"]) {
    publicPort = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = cfg.localEndpoint.port;
      defaultText = lib.literalMD "the configured collector port";
      description = "Port in GoatCounter's browser links. Use null for the standard port behind an HTTPS proxy.";
    };
    reconcile = lib.mkOption {
      default = null;
      description = "Shared native owner and per-site count-only credentials reconciled before serving.";
      type = lib.types.nullOr (lib.types.submodule {
        options = {
          adminEmail = lib.mkOption {type = lib.types.strMatching "[a-zA-Z0-9._+%-]+@[a-zA-Z0-9.-]+";};
          passwordFile = runtimeFile "Runtime file containing the shared owner's password.";
          collectLanguage = lib.mkOption {
            type = lib.types.nullOr lib.types.bool;
            default = null;
            description = "Manage language collection on report sites; null preserves the existing setting.";
          };
          sites = lib.mkOption {
            type = lib.types.attrsOf (lib.types.submodule {
              options = {
                collectIndividualPageviews = lib.mkOption {
                  type = lib.types.nullOr lib.types.bool;
                  default = null;
                  description = "Store individual pageviews for CSV export; null leaves the report setting unmanaged.";
                };
                siteHost = lib.mkOption {type = lib.types.strMatching "[a-zA-Z0-9][a-zA-Z0-9.-]*";};
                apiKeyFile = runtimeFile "Reader credential destination in a private directory owned by the service user.";
              };
            });
          };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable {
    assertions =
      [
        {
          assertion = support.isRuntimePath stateDir && builtins.match "[A-Za-z0-9][A-Za-z0-9.-]*" http.upstreamHost != null && http.port > 0;
          message = "GoatCounter needs a runtime state directory, owner hostname and positive port.";
        }
      ]
      ++ lib.optional (managed != null) {
        assertion =
          lib.allUnique (map lib.toLower ([http.upstreamHost] ++ map (s: s.siteHost) sites))
          && lib.allUnique ([managed.passwordFile] ++ map (s: s.apiKeyFile) sites);
        message = "Managed GoatCounter reports require distinct hosts and runtime credentials.";
      };
    services.podman-compose.${stackName}.instances.goatcounter = {
      exposedPorts.http = {
        port = lib.mkDefault port;
        upstreamHost = lib.mkDefault ownerSite;
      };
      source = lib.mkDefault ./compose.yaml;
      files.".env".text = ''
        GOATCOUNTER_BIND_ADDRESS=${cfg.bindAddress}
        GOATCOUNTER_PORT=${toString http.port}
        GOATCOUNTER_PUBLIC_PORT=${toString (
          if cfg.publicPort == null
          then 0
          else cfg.publicPort
        )}
        GOATCOUNTER_STATE_DIR=${stateDir}
      '';
      dirs.${stateDir} = {
        mode = "0700";
        once = false;
        user = 1000;
        group = 1000;
        scope = "container";
      };
      dataPaths = [stateDir];

      # With no active site, upstream serves first-owner enrollment at /.
      preStart =
        if managed != null
        then [
          ''
            ${imageCommand}
            ${python}/bin/python3 ${./reconcile.py} ${managedConfig} --check-password
            podman run --rm -i --network=none --log-driver=none --read-only --umask=0077 \
              -v ${lib.escapeShellArg "${stateDir}:/home/goatcounter/goatcounter-data"} \
              -v ${./prepare.sh}:/prepare.sh:ro --entrypoint /bin/sh -- "$image" /prepare.sh \
              ${lib.escapeShellArgs ([http.upstreamHost managed.adminEmail] ++ map (s: s.siteHost) sites)} \
              < ${lib.escapeShellArg managed.passwordFile}
            podman unshare ${python}/bin/python3 ${./reconcile.py} ${managedConfig}
          ''
        ]
        else [
          ''
            ${imageCommand}
            podman run --rm --network=none --log-driver=none --read-only \
              -v ${lib.escapeShellArg "${stateDir}:/home/goatcounter/goatcounter-data"} -- "$image" \
              db query -db sqlite+goatcounter-data/goatcounter.sqlite3 -format csv "SELECT 1 AS initialized FROM sites JOIN users USING (site_id)
                WHERE cname = '${http.upstreamHost}' AND state = 'a' AND length(password) > 0
                AND json_extract(access, '$.all') IN ('a', '*') LIMIT 1" | grep -Fxq 1 || {
              echo 'GoatCounter needs a local owner; bootstrap with db create site before starting.' >&2
              exit 1
            }
          ''
        ];
    };
  };
}
