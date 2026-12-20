{
  nixos = {...}: {};

  home = {
    config,
    osConfig,
    pkgs,
    ...
  }: let
    inherit (pkgs) lib;
    mcpvault = pkgs.mcpvault;
    officePowerpoint = pkgs.office-powerpoint-mcp-server;
    computerUseLinux = pkgs.computer-use-linux;
    gimpMcp = pkgs.gimp-mcp;
    mcpForBlender = pkgs.mcp-for-blender;
    # Desktop MCP servers drive a live Blender/GIMP/session, so they stay off
    # headless container profiles and on graphical hosts.
    graphicalHost = !osConfig.boot.isContainer;
    # Obsidian vault read/written by mcpvault; Obsidian itself need not run.
    obsidianVault = "${config.home.homeDirectory}/notes";
    mcpServers =
      {
        obsidian = {
          command = "${mcpvault}/bin/mcpvault";
          args = [obsidianVault];
        };
        playwright = {
          command = "${pkgs.playwright-mcp}/bin/playwright-mcp";
          args = ["--headless" "--isolated"];
        };
        powerpoint = {
          command = "${officePowerpoint}/bin/ppt_mcp_server";
        };
      }
      // lib.optionalAttrs graphicalHost {
        blender = {
          command = "${mcpForBlender}/bin/mcp-for-blender";
        };
        gimp = {
          command = "${gimpMcp}/bin/gimp-mcp-server";
        };
        computer-use-linux = {
          command = "${computerUseLinux}/bin/computer-use-linux";
          args = ["mcp"];
          # Pi's MCP adapter keeps one server process alive across calls so
          # AT-SPI element indices stay valid.
          lifecycle = "lazy-keep-alive";
        };
      };
  in {
    home.packages =
      [
        mcpvault
        officePowerpoint
        pkgs.playwright-mcp
      ]
      ++ lib.optionals graphicalHost [
        computerUseLinux
        gimpMcp
        mcpForBlender
      ];

    home.file = {
      # Shared MCP server declarations read by Pi's MCP adapter and by DSH
      # through pi2dsh + pi-mcp-adapter.
      ".config/mcp/mcp.json".text = builtins.toJSON {mcpServers = mcpServers;};
    };
  };
}
