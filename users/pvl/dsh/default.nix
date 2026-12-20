{
  nixos = {...}: {};

  home = {
    config,
    lib,
    pkgs,
    ...
  }: let
    pi2dsh = pkgs.callPackage ../../../lib/ext/pi2dsh {};
    piMcpAdapter = pkgs.callPackage ../../../lib/ext/pi/pi-mcp-adapter {};
    bladebro = pkgs.bladebro;
    dsh = pkgs.unstable.deepseek-harness;
    profileDir = ".dsh/profiles/web";

    # Bladebro's native DSH plugin imports @deepseek-ai/dsh-mcp-client from the
    # host, but its package manifest omits that peer. Declare it so DSH's linked
    # package resolver supplies the bridge instead of failing native resolution.
    bladebroForDsh =
      pkgs.runCommand "bladebro-dsh" {
        nativeBuildInputs = [pkgs.jq];
      } ''
        mkdir -p $out
        cp -R ${bladebro}/share/pi/packages/bladebro/. $out/
        chmod -R u+w $out
        jq '.peerDependencies = ((.peerDependencies // {}) + {"@deepseek-ai/dsh-mcp-client": "*"})' \
          $out/package.json > $out/package.json.next
        mv $out/package.json.next $out/package.json
      '';

    # DSH rewrites cordis.yml on every boot and package-manager operations
    # rewrite package.json, so the profile stays user-owned writable state.
    # Activation seeds the pinned files and refreshes them when this generation
    # changes; everything else in the profile remains untouched.
    manifest = builtins.toJSON {
      name = "dsh-profile-web";
      private = true;
      dependencies = {
        pi2dsh = pi2dsh.version;
        pi-mcp-adapter = piMcpAdapter.version;
        bladebro = bladebro.version;
      };
      dsh.profile.bundles = [
        "@deepseek-ai/dsh-base"
        "@deepseek-ai/dsh-web-app"
        "pi2dsh"
        "bladebro"
      ];
    };
    compatibility = builtins.toJSON {
      "pi2dsh@${pi2dsh.version}" = [dsh.version];
    };
    workspace = ''
      packages:
        - .

      nodeLinker: hoisted
      autoInstallPeers: false
    '';
    patchSeed = ''
      # Your patch layer for this dsh profile, applied after every bundle layer:
      # a top-level YAML array of loader patch entries (id-targeted config
      # overrides, disables, and insert lists; `!!js` expressions allowed).
      []
    '';
    generation = builtins.substring 0 16 (builtins.hashString "sha256" "${manifest}${compatibility}${workspace}");
  in {
    home = {
      packages = [dsh];

      # Plugin packages stay immutable Nix store links; DSH only reads them.
      file = {
        "${profileDir}/node_modules/pi2dsh".source = "${pi2dsh}/lib/node_modules/pi2dsh";
        "${profileDir}/node_modules/pi-mcp-adapter".source = "${piMcpAdapter}/lib/node_modules/pi-mcp-adapter";
        "${profileDir}/node_modules/bladebro".source = bladebroForDsh;
      };

      activation.dshWebProfile = lib.hm.dag.entryAfter ["writeBoundary"] ''
        profile=${config.home.homeDirectory}/${profileDir}
        mkdir -p "$profile/node_modules"

        if [ "$(cat "$profile/.nix-seed" 2>/dev/null)" != ${lib.escapeShellArg generation} ]; then
          printf '%s\n' ${lib.escapeShellArg manifest} > "$profile/package.json"
          printf '%s\n' ${lib.escapeShellArg compatibility} > "$profile/compatibility.json"
          printf '%s\n' ${lib.escapeShellArg workspace} > "$profile/pnpm-workspace.yaml"
          printf '%s\n' ${lib.escapeShellArg generation} > "$profile/.nix-seed"
        fi

        if [ ! -e "$profile/cordis.patch.yml" ]; then
          printf '%s\n' ${lib.escapeShellArg patchSeed} > "$profile/cordis.patch.yml"
        fi
      '';
    };
  };
}
