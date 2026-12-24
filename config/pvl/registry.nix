{registry}: let
  make = {
    domain,
    accountData,
    secretNamespace ? "pvl",
    ...
  } @ stack: let
    mkStack = args: make (args // {inherit accountData;});
    subDomain = subdomain: "${subdomain}.${domain}";
    secretsBase = ../../data/secrets + "/${secretNamespace}";
    secretsLabel = "data/secrets/${secretNamespace}";

    base = {
      inherit secretNamespace;
      activeEndpointGroup = stack.activeEndpointGroup or "home";
      constructor = mkStack;
      enableExternalConnectors = false;
      limits = {};
      org = "pvl";
      splitHorizonRole = "x2";
      tunnels = {};
      trustedCidrs = ["10.10.0.0/16" "10.89.0.0/16" "127.0.0.0/8"];
      stackBaseArgs = {
        inherit (accountData) rawUserdata rawGroupData;
        defaultUser = "pvl";
        stackSecretsBasePath = secretsBase;
        stackSecretsLabel = secretsLabel;
        defaultClientSecretsBasePath = secretsBase + "/services";
        defaultNatsSecretsBasePath = secretsBase + "/nats";
        defaultPostgresSecretsBasePath = secretsBase + "/postgres";
        defaultVmstackSecretsBasePath = secretsBase + "/vmstack";
        defaultNginxSecretsBasePath = secretsBase + "/nginx";
        defaultCaCertAgeFile = secretsBase + "/ca/ca.crt.age";
        defaultCaCertHostPath = "/etc/ssl/certs/pvl-ca.crt";
        defaultCaCertContainerPath = "/run/secrets/pvl-ca.crt";
        defaultClientIdentitySuffix = domain;
        defaultExtServiceIdentitySuffix = domain;
        defaultSecretOwner = "pvl";
        defaultSecretGroup = "pvl";
        defaultServiceIdentitySuffix = "srv.z.${domain}";
        defaultPostgresUrl = "postgresql://postgres@127.0.0.1:5432/pvl?sslmode=verify-ca";
        defaultPostgresCaCertPath = "/run/agenix/pvl-ca-cert";
        defaultPostgresAfter = ["pvl-postgres.service"];
        defaultNatsUrl = "tls://127.0.0.1:4222";
        defaultNatsCaCertPath = "/run/agenix/pvl-ca-cert";
        defaultNatsAfter = ["pvl-nats.service"];
      };
    };

    data = rec {
      roles = {
        x2 = {
          host = "pvl-x2";
          octet = 10;
        };
      };

      endpointGroups = {
        home = {
          project = "pvl";
          address = "127.0.0.1";
          weight = 100;
        };
      };

      domains = {
        apex = [domain (subDomain "www")];
        audiobookshelf = [(subDomain "audiobooks")];
        beszel = [(subDomain "beszel")];
        docs = [(subDomain "docs") (subDomain "docmost-x")];
        feishin = [(subDomain "music")];
        immich = [(subDomain "photos")];
        jellyfin = [(subDomain "jellyfin")];
        kavita = [(subDomain "books")];
        librechat = [(subDomain "librechat")];
        memos = [(subDomain "memos-x")];
        navidrome = [(subDomain "navidrome")];
        opendesign = [(subDomain "design")];
        open-webui = [(subDomain "chat")];
        paperless = [(subDomain "paperless")];
        portainer = [(subDomain "portainer")];
        stirling-pdf = [(subDomain "pdf")];
        vaultwarden = [(subDomain "vault") (subDomain "vaultwarden-x")];
      };

      services = {
        x2 = {
          audiobookshelf = {
            domain = "audiobookshelf";
            ports.http.port = 13378;
          };
          beszel = {
            domain = "beszel";
            ports.http.port = 8090;
          };
          docmost = {
            domain = "docs";
            ports.http.port = 3000;
          };
          feishin = {
            domain = "feishin";
            ports.http.port = 9180;
          };
          immich = {
            domain = "immich";
            ports.http.port = 2283;
          };
          jellyfin = {
            domain = "jellyfin";
            ports = {
              discovery.port = 7359;
              http.port = 8096;
            };
          };
          kavita = {
            domain = "kavita";
            ports.http.port = 5002;
          };
          librechat = {
            domain = "librechat";
            ports.http.port = 18094;
          };
          memos = {
            domain = "memos";
            ports.http.port = 5230;
          };
          navidrome = {
            domain = "navidrome";
            ports.http.port = 4533;
          };
          nginx.ports.http.port = 10800;
          ollama.ports.main.port = 11434;
          opendesign = {
            domain = "opendesign";
            ports.http.port = 18096;
          };
          open-webui = {
            domain = "open-webui";
            ports.http.port = 4000;
          };
          paperless = {
            domain = "paperless";
            ports.http.port = 8000;
          };
          portainer = {
            domain = "portainer";
            ports = {
              http.port = 8001;
              https.port = 9444;
            };
          };
          postgres.ports.main.port = 5432;
          shadowsocks.ports.main.port = 8388;
          stirling-pdf = {
            domain = "stirling-pdf";
            ports.http.port = 8080;
          };
          vaultwarden = {
            domain = "vaultwarden";
            ports.http.port = 2000;
          };
        };
      };

      tunnelDomains = with domains; [
        apex
        audiobookshelf
        beszel
        docs
        feishin
        immich
        jellyfin
        kavita
        memos
        navidrome
        open-webui
        paperless
        portainer
        stirling-pdf
        vaultwarden
      ];
    };
  in
    registry.mkStackRegistry (base // data // builtins.removeAttrs stack ["accountData"]);
in
  make
