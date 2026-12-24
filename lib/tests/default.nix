# Integration only. The provider owns the shared implementation checks.
{
  pkgs,
  az,
  host,
}: let
  ab = az.lib;
  args = {inherit pkgs ab;};
  bound = {
    inherit pkgs;
    inherit (host) ab;
  };
  lintDiffPackagesTest =
    pkgs.runCommand "lint-diff-packages-test" {
      nativeBuildInputs = [pkgs.bash pkgs.git pkgs.gnused pkgs.jq];
    } ''
      sed '$d' ${../../scripts/lint.sh} > lint-functions.sh
      source ./lint-functions.sh
      git init -q fixture
      cd fixture
      git config user.email fixture@example.invalid
      git config user.name Fixture
      PROJECT_NAMES=()
      manifest_package_records() {
        printf '%s\n' '{"path":"pkgs/src","watchPaths":["shared"]}' '{"path":"pkgs/live","watchPaths":["live"]}'
      }
      expect_diff() {
        local packages files
        parse_lint_args --diff --base "$1"
        packages="$(collect_changed_package_paths | tr '\0' '\n')"
        files="$(collect_root_files '*' | tr '\0' '\n')"
        [ "$packages|$files" = "$2|$3" ] || die "base $1: expected [$2|$3], got [$packages|$files]"
      }

      mkdir shared live
      touch shared/source live/tracked
      git add shared live && git commit -qm base
      expect_diff HEAD "" ""
      touch shared/gone && echo changed > live/tracked
      git add shared live && git commit -qm add
      git rm -q shared/gone
      expect_diff HEAD^ pkgs/live live/tracked
      git commit -qm deletion
      expect_diff HEAD pkgs/src ""
      expect_diff origin/master pkgs/src ""
      expect_diff HEAD~2 pkgs/live live/tracked

      git mv shared/source live/destination
      expect_diff origin/master $'pkgs/src\npkgs/live' live/destination
      git commit -qm rename
      expect_diff HEAD $'pkgs/src\npkgs/live' live/destination
      rm live/tracked
      expect_diff HEAD pkgs/live ""
      expect_diff origin/master pkgs/live ""
      git add -u live/tracked
      expect_diff HEAD pkgs/live ""
      expect_diff origin/master pkgs/live ""
      git restore --staged --worktree live/tracked
      touch live/untracked
      expect_diff HEAD pkgs/live live/untracked
      rm live/untracked
      git commit --allow-empty -qm empty
      expect_diff HEAD "" ""
      touch "$out"
    '';
  lintManifestTempCleanupTest =
    pkgs.runCommand "lint-manifest-temp-cleanup-test" {
      nativeBuildInputs = [pkgs.bash pkgs.gnused];
    } ''
      sed '$d' ${../../scripts/lint.sh} > lint-functions.sh
      source ./lint-functions.sh

      REPO_ROOT=${../..}
      test_tmpdir="$PWD/manifest-tmp"
      mktemp() {
        mkdir "$test_tmpdir"
        printf '%s\n' "$test_tmpdir"
      }

      if run_manifest_command "." "" "exec bash -c 'exit 7'"; then
        manifest_status=0
      else
        manifest_status=$?
      fi

      [ "$manifest_status" -eq 7 ]
      [ ! -e "$test_tmpdir" ]
      touch "$out"
    '';
  lintNoIfdTest =
    pkgs.runCommand "lint-no-ifd-test" {
      nativeBuildInputs = [pkgs.bash pkgs.gnused pkgs.nix];
    } ''
      sed '$d' ${../../scripts/lint.sh} > lint-functions.sh
      source ./lint-functions.sh

      NIX_CONFIG='allow-import-from-derivation = true'
      enforce_no_ifd

      [ "$NIX_CONFIG" = $'allow-import-from-derivation = true\nallow-import-from-derivation = false' ]
      effective_ifd="$(nix --extra-experimental-features nix-command config show 2>/dev/null |
        sed -n 's/^allow-import-from-derivation = //p')"
      [ "$effective_ifd" = false ]
      touch "$out"
    '';
  systemNixModule = ../profiles/policy/nix.nix;
  evalNixConfig = {
    specialArgs ? {},
    extraModules ? [],
  }: let
    effectiveSpecialArgs =
      {
        inherit (host) ab;
        repository.nix = {
          substituters = [];
          trustedPublicKeys = [];
        };
      }
      // specialArgs;
  in
    import (pkgs.path + "/nixos/lib/eval-config.nix") {
      system = pkgs.stdenv.hostPlatform.system;
      inherit pkgs;
      specialArgs = effectiveSpecialArgs;
      modules =
        [
          systemNixModule
        ]
        ++ extraModules;
    };
  repoRegistry = {
    nix = {
      host = "test-cache";
      url = "http://test-cache:5000";
    };
    containers = {
      host = "test-registry";
      url = "https://registry.example.test";
    };
  };
  repositoryNix = {
    substituters = [repoRegistry.nix.url];
    trustedPublicKeys = [
      "test-cache-1:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };
  repoRegistryConfig =
    (evalNixConfig {
      specialArgs.repository.nix = repositoryNix;
      extraModules = [
        ({repository, ...}: {
          environment.etc."repo-registry-test".text = builtins.toJSON repository.nix;
        })
      ];
    }).config;
  defaultRepoRegistryConfig = (evalNixConfig {}).config;
  repoRegistryTest = assert repoRegistry.containers.url == "https://registry.example.test";
  assert builtins.head repoRegistryConfig.nix.settings.extra-substituters == repoRegistry.nix.url;
  assert builtins.fromJSON repoRegistryConfig.environment.etc."repo-registry-test".text == repositoryNix;
  assert builtins.head repoRegistryConfig.nix.settings.extra-trusted-public-keys == builtins.head repositoryNix.trustedPublicKeys;
  assert builtins.length repoRegistryConfig.nix.settings.extra-trusted-public-keys == 6;
  assert defaultRepoRegistryConfig.nix.settings.extra-substituters
  == [
    "https://nix-community.cachix.org"
    "https://numtide.cachix.org"
    "https://cache.numtide.com"
    "https://go-overlay.cachix.org"
    "https://fenix.cachix.org"
  ];
  assert defaultRepoRegistryConfig.nix.settings.extra-trusted-public-keys
  == [
    "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
    "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    "go-overlay.cachix.org-1:rJ155O3K6WUyUcoKE4MqcC6JcLlK2vPXnP5/76BxWD8="
    "fenix.cachix.org-1:ecJhr+RdYEdcVgUkjruiYhjbBloIEGov7bos90cZi0Q="
  ];
  assert defaultRepoRegistryConfig.system.stateVersion == "25.11";
  assert defaultRepoRegistryConfig.nixpkgs.config.allowUnfree;
  assert defaultRepoRegistryConfig.nix.gc.automatic;
  assert defaultRepoRegistryConfig.nix.gc.dates == ["weekly"];
  assert defaultRepoRegistryConfig.nix.gc.options == "--delete-older-than 14d";
    pkgs.runCommand "nix-repo-registry-test" {} ''
      touch "$out"
    '';
  prismLlamaCppPackageTest = pkgs.runCommand "prism-llama-cpp-package-test" {} ''
    test -x ${pkgs.prism-llama-cpp-rocm}/llama-server
    test -x ${pkgs.prism-llama-cpp-cuda}/llama-server
    test "${
      if pkgs.prism-llama-cpp-rocm.meta ? mainProgram
      then "true"
      else "false"
    }" = false
    test "${
      if pkgs.prism-llama-cpp-cuda.meta ? mainProgram
      then "true"
      else "false"
    }" = false
    touch "$out"
  '';
in
  {
    lib-lint-diff-packages = lintDiffPackagesTest;
    lib-lint-manifest-temp-cleanup = lintManifestTempCleanupTest;
    lib-lint-no-ifd = lintNoIfdTest;
    lib-lint-markdown = import ../../scripts/tests/lint-markdown.nix {inherit pkgs;};
    lib-nix-repo-registry = repoRegistryTest;
    lib-incus-module = import ./incus.nix {inherit ab host pkgs;};
    lib-podman-compose-module = import ./podman.nix {inherit ab host pkgs;};
    lib-profiles-incus-lxc = import ../profiles/tests/incus-lxc.nix bound;
    lib-website-adapters = import ./repository/website-adapters.nix bound;
    lib-stalwart-cli = import ../ext/stalwart-cli/tests args;
    lib-nvidia-updater = import ../ext/nvidia/tests args;
    lib-pi-updater = import ../ext/pi/tests args;
    lib-prism-llama-cpp-updater = import ../ext/prism-llama-cpp/tests args;
    lib-gcp-vms-firewall = import ../../pkgs/ext/gcp-vms/tests {inherit pkgs;};
    lib-kanidm-cli-metadata = import ../../pkgs/ext/kanidm-server/tests/cli.nix {inherit pkgs;};
    lib-opendesign-managed-byok-provider = (import ../../pkgs/ext/opendesign/tests {inherit pkgs;}).managed-byok-provider;
    lib-cloudflare-validation = import ../../tf/tests {inherit pkgs;};
  }
  // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
    lib-stalwart-helper = az.checks.x86_64-linux.lib-stalwart-helper;
    lib-prism-llama-cpp-package = prismLlamaCppPackageTest;
  }
