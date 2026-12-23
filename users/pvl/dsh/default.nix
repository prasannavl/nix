{
  nixos = {...}: {};

  home = {pkgs, ...}: let
    pi2dsh = pkgs.callPackage ../../../lib/ext/pi2dsh {};
    piMcpAdapter = pkgs.callPackage ../../../lib/ext/pi/pi-mcp-adapter {};
    bladebro = pkgs.bladebro;
    dsh = pkgs.unstable.deepseek-harness;
    profileDir = ".dsh/profiles/web";
    subagentCodex = "${dsh}/libexec/dsh/packages/subagent/subagent-codex";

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
  in {
    home = {
      packages = [dsh];

      # The profile is read-only declarative input. DSH rewrites only
      # cordis.yml, which it creates itself, so that file and the optional
      # user-owned cordis.patch.yml stay out of Home Manager. Plugin
      # add/remove through DSH's manager is therefore unavailable here.
      file = {
        "${profileDir}/package.json".text = builtins.toJSON {
          name = "dsh-profile-web";
          private = true;
          dependencies = {
            pi2dsh = pi2dsh.version;
            pi-mcp-adapter = piMcpAdapter.version;
            bladebro = bladebro.version;
            "@deepseek-ai/dsh-subagent-codex" = "link:${subagentCodex}";
          };
          dsh.profile.bundles = [
            "@deepseek-ai/dsh-base"
            "@deepseek-ai/dsh-web-app"
            "pi2dsh"
            "bladebro"
            "@deepseek-ai/dsh-experimental-voice-input-bundle"
            "@deepseek-ai/dsh-experimental-auto-review"
            "@deepseek-ai/dsh-experimental-forge-bundle"
            "@deepseek-ai/dsh-experimental-plugin-market-bundle"
            "@deepseek-ai/dsh-experimental-inspector-profile"
            "@deepseek-ai/dsh-experimental-cot-translation-bundle"
            "@deepseek-ai/dsh-subagent-codex"
          ];
        };
        "${profileDir}/compatibility.json".text = builtins.toJSON {
          "pi2dsh@${pi2dsh.version}" = [dsh.version];
        };
        "${profileDir}/pnpm-workspace.yaml".text = ''
          packages:
            - .

          nodeLinker: hoisted
          autoInstallPeers: false
        '';
        "${profileDir}/node_modules/pi2dsh".source = "${pi2dsh}/lib/node_modules/pi2dsh";
        "${profileDir}/node_modules/pi-mcp-adapter".source = "${piMcpAdapter}/lib/node_modules/pi-mcp-adapter";
        "${profileDir}/node_modules/bladebro".source = bladebroForDsh;
        "${profileDir}/node_modules/@deepseek-ai/dsh-subagent-codex".source = subagentCodex;
      };
    };
  };
}
