{
  pkgs,
  paths ? import ../../validation/paths.nix {inherit (pkgs) lib;},
}: let
  inherit (pkgs) lib stdenvNoCC;
  prepareProject = ''
    if [ ! -f bun.lock ] || [ ! -f package.json ]; then
      echo "Bun packaging requires package.json and bun.lock in the project root" >&2
      exit 1
    fi
    if [ -n "$(find . -name node_modules -print -quit)" ]; then
      echo "Bun packaging requires source without node_modules" >&2
      exit 1
    fi
    export HOME="$(mktemp -d "$TMPDIR/bun-home.XXXXXX")"
    export BUN_INSTALL_CACHE_DIR="$(mktemp -d "$TMPDIR/bun-cache.XXXXXX")"
  '';

  fetchDeps = {
    bun,
    src,
    hash,
  }:
    stdenvNoCC.mkDerivation {
      name = "bun-deps";
      inherit src;
      nativeBuildInputs = [bun];
      SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      impureEnvVars = lib.fetchers.proxyImpureEnvVars;
      dontConfigure = true;
      dontBuild = true;
      dontFixup = true;
      outputHashMode = "recursive";
      outputHashAlgo = "sha256";
      outputHash = hash;
      installPhase = ''
        ${prepareProject}
        umask 022
        # Auto-install index links point at the builder's absolute cache path.
        export BUN_FEATURE_FLAG_DISABLE_INSTALL_INDEX=1
        mkdir "$out"
        cp bun.lock "$out/bun.lock"
        platforms=(--os='*' --cpu='*' --libc='*')
        ${lib.getExe bun} pm fetch --frozen-lockfile --ignore-scripts "''${platforms[@]}"
        cmp bun.lock "$out/bun.lock"
        # Bun selects and validates locked entries; Nix hashes the tree, not pack order.
        pack="$TMPDIR/bun-deps.pack"
        ${lib.getExe bun} pm cache pack "$pack" "''${platforms[@]}"
        # Keep Bun's staging on the cache filesystem, even if $out is on another mount.
        cache="$TMPDIR/bun-deps-cache"
        mkdir "$cache"
        BUN_INSTALL_CACHE_DIR="$cache" ${lib.getExe bun} pm cache unpack "$pack"
        absoluteLink=$(find "$cache" -type l -lname '/*' -print -quit)
        if [ -n "$absoluteLink" ]; then
          echo "Bun dependency cache contains an absolute symlink: $absoluteLink" >&2
          exit 1
        fi
        mv "$cache" "$out/cache"
      '';
    };

  source = import ./source.nix {inherit pkgs paths;};
  buildBun = assert lib.assertMsg (stdenvNoCC.buildPlatform.config == stdenvNoCC.hostPlatform.config)
  "ab.build.bun installs dependencies for the native build platform";
    lib.extendMkDerivation {
      constructDrv = stdenvNoCC.mkDerivation;
      extendDrvArgs = finalAttrs: args: let
        bunExe = lib.getExe finalAttrs.bun;
        # For upstream package scripts with a node shebang. A declared Node takes precedence.
        nodeCompat = pkgs.linkFarm "bun-node-compat" {"bin/node" = bunExe;};
        bunDeps = fetchDeps {
          bun = finalAttrs.bun;
          src = finalAttrs.bunDepsSrc;
          hash = finalAttrs.bunDepsHash;
        };
      in {
        bun = args.bun or pkgs.bun;
        bunDepsSrc = args.bunDepsSrc or finalAttrs.src;
        nativeBuildInputs = [finalAttrs.bun] ++ (args.nativeBuildInputs or []);
        preConfigurePhases = ["installBunDepsPhase"] ++ (args.preConfigurePhases or []);
        installBunDepsPhase = ''
          ${prepareProject}
          printf '%s\n' '[install]' 'auto = "disable"' 'offline = true' > "$HOME/.bunfig.toml"
          if ! cmp -s bun.lock ${bunDeps}/bun.lock; then
            echo "Bun dependency cache and bun.lock differ; update bunDepsHash" >&2
            exit 1
          fi
          export PATH="$PATH:${nodeCompat}/bin"
          cp -R --reflink=auto ${bunDeps}/cache/. "$BUN_INSTALL_CACHE_DIR"
          chmod -R u+w "$BUN_INSTALL_CACHE_DIR"
          ${bunExe} install --offline --frozen-lockfile --ignore-scripts --backend=copyfile
          if [ -d node_modules ]; then
            patchShebangs --build node_modules
          fi
        '';
        buildPhase =
          args.buildPhase or ''
            runHook preBuild
            ${bunExe} --no-install run build
            runHook postBuild
          '';
        passthru = (args.passthru or {}) // {inherit bunDeps;};
      };
    };
in
  buildBun
  // {
    inherit source;
    webStatic = import ./web-static.nix {inherit pkgs paths buildBun source;};
  }
