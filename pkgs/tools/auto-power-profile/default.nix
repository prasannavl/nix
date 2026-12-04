{
  pkgs,
  ab,
}: let
  lib = pkgs.lib;
  python = pkgs.python3.withPackages (ps: [ps.pygobject3]);
  gioTypelibPath = "${lib.getLib pkgs.glib}/lib/girepository-1.0";
  build = pkgs.stdenvNoCC.mkDerivation {
    pname = "auto-power-profile";
    version = "0.1.0";
    src = ./.;
    nativeBuildInputs = [pkgs.makeWrapper];
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm644 auto-power-profile.py "$out/libexec/auto-power-profile.py"
      makeWrapper ${lib.getExe python} "$out/bin/auto-power-profile" \
        --add-flags "-sB $out/libexec/auto-power-profile.py" \
        --set GI_TYPELIB_PATH "${gioTypelibPath}"
      runHook postInstall
    '';

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      export GI_TYPELIB_PATH="${gioTypelibPath}"
      ${lib.getExe python} -sB tests/test_policy.py "$out/libexec/auto-power-profile.py"
      "$out/bin/auto-power-profile" --help
      runHook postInstallCheck
    '';

    passthru.nixosModule = import ./nixos-module.nix;

    meta = {
      description = "Switch between Power Saver on battery and Balanced on AC";
      mainProgram = "auto-power-profile";
      license = lib.licenses.mit;
      platforms = lib.platforms.linux;
    };
  };
in
  ab.build.python {
    inherit pkgs build;
    devShellPackages = [python pkgs.ruff];
  }
