{
  pkgs,
  ab,
}: let
  build = pkgs.stdenvNoCC.mkDerivation {
    pname = "hello-web-static";
    version = "0.1.0";
    src = ./.;

    installPhase = ''
      runHook preInstall

      install -d "$out/share/hello-web-static"
      cp -r site/. "$out/share/hello-web-static/"

      runHook postInstall
    '';

    meta = {
      description = "Static hello-world web site assets";
    };
  };
in
  ab.build.staticWeb {
    build = build;
    devRoot = "site";
    enableLint = false;
    enableLintFix = false;
  }
