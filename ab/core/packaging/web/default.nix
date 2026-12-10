{
  pkgs,
  paths,
  devTools,
}: let
  validateStaticRoot = pkgs.writeShellScript "validate-static-root" ''
    exec ${pkgs.python3}/bin/python3 ${./compose.py} validate "$@"
  '';
in {
  devTools = devTools;
  release = import ./release.nix {inherit (pkgs) lib;};
  static.compose = import ./compose-static-root.nix {inherit pkgs paths validateStaticRoot;};
  tools.validateStaticRoot = validateStaticRoot;
  tools.externalizeInlineScript = pkgs.writeScript "externalize-inline-script" (
    "#!${pkgs.python3}/bin/python3\n" + builtins.readFile ./externalize-inline-script.py
  );
}
