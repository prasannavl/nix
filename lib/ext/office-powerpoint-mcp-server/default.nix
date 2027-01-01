{
  fetchurl,
  lib,
  python3Packages,
}: let
  source = (import ./sources.nix).office-powerpoint-mcp-server;
in
  python3Packages.buildPythonApplication {
    pname = source.package;
    version = source.version;

    src = fetchurl {
      url = source.url;
      hash = source.hash;
    };

    pyproject = true;
    build-system = [python3Packages.hatchling];

    dependencies = [
      python3Packages.fonttools
      # Upstream declares no upper bound but imports the SDK 1.x FastMCP API.
      (python3Packages.mcp_1 or python3Packages.mcp)
      python3Packages.pillow
      python3Packages.python-pptx
    ];
    pythonImportsCheck = ["ppt_mcp_server"];

    meta = {
      description = "MCP server for creating and editing PowerPoint decks";
      homepage = "https://github.com/${source.owner}/${source.repo}";
      license = lib.licenses.mit;
      mainProgram = "ppt_mcp_server";
      platforms = lib.platforms.all;
    };
  }
