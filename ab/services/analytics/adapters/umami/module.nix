{
  lib,
  support,
  collectorModule,
}: {
  stackName,
  servicesPath ? ["services" stackName],
  port ? 3000,
  appSecretFile ? null,
  databaseUrlFile ? null,
  runAs ? {
    user = 1001;
    group = 65533;
  },
}: {config, ...}: let
  cfg = lib.getAttrFromPath (servicesPath ++ ["umami"]) config;
  http = config.services.podman-compose.${stackName}.instances.umami.exposedPorts.http;
  secret = file: {
    inherit file;
    inherit (runAs) user group;
    scope = "container";
    mode = "0400";
    readOnly = true;
    services = ["umami"];
  };
in {
  imports = [
    (collectorModule {
      inherit stackName servicesPath;
      adapter = "umami";
    })
  ];

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = support.isRuntimePath appSecretFile && support.isRuntimePath databaseUrlFile;
        message = "Local Umami requires appSecretFile and databaseUrlFile pointing to runtime credentials.";
      }
      {
        assertion = lib.types.ints.unsigned.check runAs.user && lib.types.ints.unsigned.check runAs.group && http.port > 0;
        message = "Umami needs a positive port and numeric container user/group.";
      }
    ];
    services.podman-compose.${stackName}.instances.umami = {
      exposedPorts.http.port = lib.mkDefault port;
      source = lib.mkDefault ./compose.yaml;
      files.".env".text = ''
        UMAMI_BIND_ADDRESS=${cfg.bindAddress}
        UMAMI_PORT=${toString http.port}
        UMAMI_USER=${toString runAs.user}
        UMAMI_GROUP=${toString runAs.group}
        UMAMI_CREDENTIAL_LAUNCHER=${./start.sh}
      '';
      fileSecrets =
        lib.optionalAttrs (appSecretFile != null) {appSecret = secret appSecretFile;}
        // lib.optionalAttrs (databaseUrlFile != null) {databaseUrl = secret databaseUrlFile;};
    };
  };
}
