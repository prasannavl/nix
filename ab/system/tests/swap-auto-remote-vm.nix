{pkgs}: let
  inherit
    (import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs)
    snakeOilPrivateKey
    snakeOilPublicKey
    ;
  tlsCertificate = pkgs.runCommand "swap-auto-headscale-certificate" {nativeBuildInputs = [pkgs.openssl];} ''
    mkdir "$out"
    openssl req \
      -x509 -newkey rsa:2048 -sha256 -nodes \
      -not_before 20200101000000Z -not_after 21200101000000Z \
      -out "$out/cert.pem" -keyout "$out/key.pem" \
      -subj /CN=headscale -addext subjectAltName=DNS:headscale
  '';
  remoteAccess = {
    services.tailscale = {
      enable = true;
      disableUpstreamLogging = true;
    };
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };
    security.pki.certificateFiles = ["${tlsCertificate}/cert.pem"];
    users.users.root.openssh.authorizedKeys.keys = [snakeOilPublicKey];
    networking.firewall.trustedInterfaces = ["tailscale0"];
  };

  mkFailureNode = {
    bootFailure ? false,
    failure,
  }: {
    lib,
    pkgs,
    ...
  }: let
    swapConfiguration = {
      imports = [../storage/swap-auto.nix];
      virtualisation.fileSystems."/swap" = {
        device = "/dev/vdb";
        fsType = "btrfs";
        options = ["subvol=@swap" "nofail" "x-systemd.device-timeout=10s"];
      };
      swapDevices = lib.mkOverride 5 [
        {
          device = "/swap/swap0";
          size = 64;
          options = ["nofail"];
        }
      ];
      systemd.services =
        {
          prepare-btrfs-swap-subvolume-swap = {
            after = ["setup-swap-test-device.service"];
            requires = ["setup-swap-test-device.service"];
          };
        }
        // lib.optionalAttrs (failure == "creation") {
          "mkswap-swap-swap0".script = lib.mkForce ''
            exit 1
          '';
        }
        // lib.optionalAttrs (failure == "activation") {
          "mkswap-swap-swap0".script = lib.mkForce ''
            ${pkgs.coreutils}/bin/truncate --size 64M /swap/swap0
          '';
        };
    };
  in {
    imports =
      [remoteAccess]
      ++ lib.optional bootFailure swapConfiguration;
    virtualisation.emptyDiskImages = [512];
    boot.initrd.availableKernelModules = ["virtio_blk"];
    systemd.services.setup-swap-test-device = {
      description = "Set up the failing swap test device";
      wantedBy = ["multi-user.target"];
      before = ["multi-user.target"];
      after = ["dev-vdb.device"];
      requires = ["dev-vdb.device"];
      path = [pkgs.btrfs-progs pkgs.util-linux];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        PrivateMounts = true;
        RuntimeDirectory = "setup-swap-test-device";
      };
      script = ''
        mount_path=/run/setup-swap-test-device

        mkfs.btrfs --force /dev/vdb
        mount --types btrfs --options subvolid=5 -- /dev/vdb "$mount_path"
        ${lib.optionalString (failure == "preparation") ''
          mkdir "$mount_path/@swap"
        ''}
        umount "$mount_path"
      '';
    };
    specialisation = lib.mkIf (!bootFailure) {
      failing.configuration = swapConfiguration;
    };
  };
in
  pkgs.testers.runNixOSTest {
    name = "swap-auto-remote-recovery";
    globalTimeout = 600;

    nodes = {
      headscale = {
        services.headscale = {
          enable = true;
          port = 8080;
          settings = {
            server_url = "https://headscale";
            ip_prefixes = ["100.64.0.0/10"];
            derp = {
              server = {
                enabled = true;
                region_id = 999;
                stun_listen_addr = "0.0.0.0:3478";
              };
              urls = [];
            };
            dns = {
              base_domain = "tailnet";
              override_local_dns = false;
            };
          };
        };
        services.nginx = {
          enable = true;
          virtualHosts.headscale = {
            addSSL = true;
            sslCertificate = "${tlsCertificate}/cert.pem";
            sslCertificateKey = "${tlsCertificate}/key.pem";
            locations."/" = {
              proxyPass = "http://127.0.0.1:8080";
              proxyWebsockets = true;
            };
          };
        };
        networking.firewall = {
          allowedTCPPorts = [443];
          allowedUDPPorts = [3478];
        };
        environment.systemPackages = [pkgs.headscale];
      };

      peer = {
        imports = [remoteAccess];
        environment.systemPackages = [pkgs.curl];
      };

      prepare_failure = mkFailureNode {failure = "preparation";};
      create_failure = mkFailureNode {failure = "creation";};
      activate_failure = mkFailureNode {failure = "activation";};
      prepare_boot_failure = mkFailureNode {
        bootFailure = true;
        failure = "preparation";
      };
      create_boot_failure = mkFailureNode {
        bootFailure = true;
        failure = "creation";
      };
      activate_boot_failure = mkFailureNode {
        bootFailure = true;
        failure = "activation";
      };
    };

    testScript = ''
      import shlex
      import signal

      def wait_for_backdoor(machine):
          def timed_out(_signum, _frame):
              raise TimeoutError(f"{machine.name}: test shell did not connect")

          # wait_for_unit's timeout cannot bound the initial shell connection.
          with subtest(f"{machine.name}: boot to test shell"):
              previous = signal.signal(signal.SIGALRM, timed_out)
              signal.alarm(90)
              try:
                  machine.connect()
              finally:
                  signal.alarm(0)
                  signal.signal(signal.SIGALRM, previous)

      headscale.start()
      peer.start()
      wait_for_backdoor(headscale)
      wait_for_backdoor(peer)
      headscale.wait_for_unit("headscale.service", timeout=30)
      with subtest("Headscale reachable over trusted HTTPS"):
          peer.wait_until_succeeds("curl --fail --silent --show-error --max-time 3 https://headscale/health", timeout=30)
      headscale.succeed("headscale users create test")
      auth_key = headscale.succeed("headscale preauthkeys -u 1 create --reusable").strip()
      up_command = f"tailscale up --timeout=60s --login-server https://headscale --auth-key {shlex.quote(auth_key)}"

      def join_tailnet(machine):
          machine.wait_for_unit("tailscaled.service", timeout=30)
          machine.succeed(up_command, timeout=75)
          machine.wait_until_succeeds("test -n \"$(tailscale ip -4)\"", timeout=30)

      join_tailnet(peer)
      peer.succeed("install --directory --mode 0700 /root/.ssh")
      peer.succeed("install --mode 0600 ${snakeOilPrivateKey} /root/.ssh/swap-auto-test")

      def assert_remote_access(machine):
          tailnet_ip = machine.succeed("tailscale ip -4").strip()
          with subtest(f"{machine.name}: SSH over tailnet"):
              peer.wait_until_succeeds(
                  "timeout 5 ssh -i /root/.ssh/swap-auto-test -o BatchMode=yes -o ConnectTimeout=2 "
                  "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "
                  f"root@{shlex.quote(tailnet_ip)} true",
                  timeout=60,
              )

      def assert_failure_survival(machine):
          machine.succeed("systemctl is-active multi-user.target && systemctl is-active sshd.service && systemctl is-active tailscaled.service")
          machine.succeed("test -z \"$(swapon --show=NAME --noheadings)\"")
          assert_remote_access(machine)

      def assert_preparation_failure(machine):
          machine.succeed("systemctl is-failed prepare-btrfs-swap-subvolume-swap.service")
          machine.succeed("systemctl show --property=ActiveState --value swap.mount | grep --fixed-strings --line-regexp inactive")
          machine.succeed("! mountpoint --quiet /swap")

      def assert_creation_failure(machine):
          machine.succeed("systemctl show --property=Result --value prepare-btrfs-swap-subvolume-swap.service | grep --fixed-strings success")
          machine.succeed("systemctl is-active swap.mount")
          machine.succeed("systemctl is-failed mkswap-swap-swap0.service")
          machine.succeed("! systemctl is-active swap-swap0.swap")

      def assert_activation_failure(machine):
          machine.succeed("systemctl show --property=Result --value prepare-btrfs-swap-subvolume-swap.service | grep --fixed-strings success")
          machine.succeed("systemctl is-active swap.mount")
          machine.succeed("systemctl show --property=Result --value mkswap-swap-swap0.service | grep --fixed-strings success")
          machine.succeed("systemctl is-failed swap-swap0.swap")

      # Keep the control plane and peer up, but run only one failure pair at a time.
      for live, boot, assert_failure in [
          (prepare_failure, prepare_boot_failure, assert_preparation_failure),
          (create_failure, create_boot_failure, assert_creation_failure),
          (activate_failure, activate_boot_failure, assert_activation_failure),
      ]:
          live.start()
          boot.start()
          for machine in [live, boot]:
              wait_for_backdoor(machine)
              machine.wait_for_unit("multi-user.target", timeout=45)
              machine.succeed("systemctl start setup-swap-test-device.service", timeout=60)
              machine.succeed("systemctl is-active setup-swap-test-device.service")
              join_tailnet(machine)

          assert_remote_access(live)
          status, output = live.execute("timeout 120 /run/current-system/specialisation/failing/bin/switch-to-configuration test", timeout=130)
          assert status == 4, f"expected failed units from activation, got {status}: {output}"
          for machine in [live, boot]:
              assert_failure_survival(machine)
              assert_failure(machine)
              machine.shutdown()
    '';
  }
