{pkgs}: let
  lib = pkgs.lib;
  node =
    (import (pkgs.path + "/nixos/lib/eval-config.nix") {
      pkgs = pkgs;
      system = pkgs.stdenv.hostPlatform.system;
      modules = [
        ../vector-agent.nix
        {
          networking.hostName = "fixture";
          system.stateVersion = "26.05";
          services.vector-agent = {
            enable = true;
            nginxRequests.enable = true;
            httpProbes = {
              available = "http://127.0.0.1:19001/health";
              missing = "http://127.0.0.1:19001/missing";
            };
            hub = {
              logsAddress = "unused:6000";
              metricsAddress = "unused:6001";
              tls = {
                enable = true;
                caCertPath = "ca.pem";
                clientCertPath = "cert.pem";
                clientKeyPath = "key.pem";
              };
            };
          };
        }
      ];
    }).config;
  fixture = pkgs.writeText "request-storage.json" (builtins.toJSON {
    agent = node.services.vector.settings;
    blackboxConfig = node.services.prometheus.exporters.blackbox.configFile;
    hub = import ../vector-hub.nix {inherit lib;} {
      # The fixture retains only the actual metrics listener, transform and sink.
      ingressTls = {
        enabled = true;
        verify_certificate = true;
        ca_file = "ca.pem";
        crt_file = "cert.pem";
        key_file = "key.pem";
      };
      victoria = lib.genAttrs ["logs" "metrics" "traces"] (_: "http://127.0.0.1");
    };
    dashboard = import ../dashboards/website-requests.nix {
      datasource = "fixture";
      uid = "requests";
    };
  });
in
  pkgs.runCommand "website-request-storage" {
    nativeBuildInputs = [pkgs.openssl pkgs.python3 pkgs.vector pkgs.victoriametrics pkgs.prometheus-blackbox-exporter];
  } ''
    openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=test-ca \
      -keyout ca-key.pem -out ca.pem 2>/dev/null
    openssl req -new -newkey rsa:2048 -nodes -subj /CN=localhost \
      -keyout key.pem -out req.pem 2>/dev/null
    printf '%s\n' 'subjectAltName=IP:127.0.0.1' 'extendedKeyUsage=serverAuth,clientAuth' > extensions
    openssl x509 -req -in req.pem -CA ca.pem -CAkey ca-key.pem -CAcreateserial \
      -days 1 -extfile extensions -out cert.pem
    python3 ${./request-storage.py} ${fixture}
    touch "$out"
  ''
