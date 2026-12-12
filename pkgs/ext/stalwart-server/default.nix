{
  applyPatches,
  dockerTools,
  fetchFromGitHub,
  craneLib ? null,
  lib,
  llvmPackages,
  cmake,
  pkg-config,
  ab,
  rustPlatform,
  stdenvNoCC,
}: let
  source = (import ./sources.nix).stalwart-server;
  inherit (source) version rev upstreamCommit;
  patchHash = builtins.substring 0 12 (builtins.hashString "sha256" ''
    ${builtins.readFile ./bind-auth-dn-template.patch}
    ${builtins.readFile ./imap-starttls-auth.patch}
    ${builtins.readFile ./calendar-mailto-normalization.patch}
    ${builtins.readFile ./calendar-floating-timezone-summary.patch}
    ${builtins.readFile ./dmarc-without-mail-from-spf.patch}
    ${builtins.readFile ./calendar-imip-method-fallback-policy.patch}
    ${builtins.readFile ./calendar-default-display-name-policy.patch}
    ${builtins.readFile ./calendar-organizer-attendee-export-policy.patch}
    ${builtins.readFile ./calendar-organizer-snapshot-dedupe-policy.patch}
    ${builtins.readFile ./calendar-reply-sender-detection-policy.patch}
    ${builtins.readFile ./calendar-organizer-cn-from-identity-policy.patch}
    ${builtins.readFile ./imap-idle-selected-mailbox-updates.patch}
    ${builtins.readFile ./imap-store-pipeline-sync.patch}
    ${builtins.readFile ./imap-quota-empty-root-compat.patch}
    ${builtins.readFile ./opentelemetry-git-source.patch}
  '');
  imageName = "localhost/abird/stalwart";
  imageTag = "${version}-bind-template-${patchHash}";
  imageRef = "${imageName}:${imageTag}";

  # v0.16.11 locks opentelemetry to a deleted fork; the locked rev is an upstream
  # commit, so repoint it. Rewrite must land in `src`: vendored and build trees
  # each carry a Cargo.lock and cargoSetupHook rejects a mismatch.
  src = applyPatches {
    src = fetchFromGitHub {
      inherit (source) owner repo;
      inherit rev;
      hash = source.srcHash;
    };
    patches = [./opentelemetry-git-source.patch];
  };

  patches = [
    ./bind-auth-dn-template.patch
    ./imap-starttls-auth.patch
    ./calendar-mailto-normalization.patch
    ./calendar-floating-timezone-summary.patch
    ./dmarc-without-mail-from-spf.patch
    ./calendar-imip-method-fallback-policy.patch
    ./calendar-default-display-name-policy.patch
    ./calendar-organizer-attendee-export-policy.patch
    ./calendar-organizer-snapshot-dedupe-policy.patch
    ./calendar-reply-sender-detection-policy.patch
    ./calendar-organizer-cn-from-identity-policy.patch
    ./imap-idle-selected-mailbox-updates.patch
    ./imap-store-pipeline-sync.patch
    ./imap-quota-empty-root-compat.patch
  ];

  cargoExtraArgs = "--locked -p stalwart";
  commonRustAttrs = {
    pname = "stalwart-server";
    inherit version src;
    cargoHash = source.cargoHash;
    nativeBuildInputs = [
      cmake
      llvmPackages.libclang
      pkg-config
    ];
    LIBCLANG_PATH = "${lib.getLib llvmPackages.libclang}/lib";
    preBuild = ''
      export CARGO_PROFILE_RELEASE_CODEGEN_UNITS=8
      export CARGO_PROFILE_RELEASE_LTO=thin
      echo "Stalwart release profile override: codegen-units=$CARGO_PROFILE_RELEASE_CODEGEN_UNITS lto=$CARGO_PROFILE_RELEASE_LTO"
    '';

    meta = {
      description = "Stalwart Mail and Collaboration Server";
      homepage = "https://github.com/stalwartlabs/stalwart";
      license = [lib.licenses.agpl3Only];
      mainProgram = "stalwart";
      platforms = lib.platforms.linux;
    };
  };

  server = ab.build.crane {
    inherit cargoExtraArgs craneLib rustPlatform;
    attrs = commonRustAttrs;
    # The dependency build uses real sources; test only the final, patched server.
    depsOnlyAttrs.doCheck = false;
    finalAttrs = {
      inherit patches;
    };
    fallbackAttrs = {
      inherit patches;
      buildAndTestSubdir = "crates/main";
    };
  };

  upstreamImage = dockerTools.pullImage {
    imageName = "stalwartlabs/stalwart";
    imageDigest = source.imageDigest;
    finalImageName = "stalwartlabs/stalwart";
    finalImageTag = "v${version}";
    hash = source.imageHash;
  };

  serverLayer = stdenvNoCC.mkDerivation {
    pname = "stalwart-server-layer";
    inherit version;
    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -D -m 0755 ${server}/bin/stalwart $out/usr/local/bin/stalwart
      runHook postInstall
    '';
  };

  image = dockerTools.buildImage {
    name = imageName;
    tag = imageTag;
    fromImage = upstreamImage;
    copyToRoot = serverLayer;

    config = {
      Entrypoint = ["/usr/local/bin/stalwart"];
      Cmd = [
        "--config"
        "/etc/stalwart/config.json"
      ];
      WorkingDir = "/var/lib/stalwart";
      User = "stalwart";
      ExposedPorts = {
        "25/tcp" = {};
        "110/tcp" = {};
        "143/tcp" = {};
        "443/tcp" = {};
        "465/tcp" = {};
        "587/tcp" = {};
        "993/tcp" = {};
        "995/tcp" = {};
        "4190/tcp" = {};
        "8080/tcp" = {};
      };
      Volumes = {
        "/etc/stalwart" = {};
        "/var/lib/stalwart" = {};
      };
      Labels = {
        "org.opencontainers.image.source" = "https://github.com/stalwartlabs/stalwart";
        "org.opencontainers.image.revision" = upstreamCommit;
        "org.opencontainers.image.version" = "v${version}";
        "ai.abird.patch.bindAuthDnTemplate" = patchHash;
      };
    };
  };
in
  image
  // {
    passthru = {
      inherit
        imageName
        imageRef
        imageTag
        patchHash
        server
        src
        upstreamCommit
        version
        ;
      upstreamImageDigest = source.imageDigest;
      pkgOps = {
        path = "pkgs/ext/stalwart-server";
        watchPaths = [
          "lib/ext/stalwart-cli"
          "ab/services/stalwart/helper.sh"
        ];
        checks.test = {
          command = ''cd "$repo_root" && nix build --no-link .#checks.${stdenvNoCC.hostPlatform.system}.lib-stalwart-{cli,helper}'';
          runtimeInputs = [];
        };
      };
    };

    meta = {
      description = "Patched Stalwart server image";
      homepage = "https://github.com/stalwartlabs/stalwart";
      license = [lib.licenses.agpl3Only];
      platforms = lib.platforms.linux;
    };
  }
