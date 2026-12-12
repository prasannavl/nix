{
  pkgs,
  policy,
  imageQuery,
}: let
  inherit (pkgs.lib) fileset;
  policyFile = pkgs.writeText "update-policy.json" (builtins.toJSON policy);
  runtime = fileset.toSource {
    root = ./.;
    fileset = fileset.unions [
      ./update.sh
      ./lib.sh
      ./helper.py
      ./images.py
      ./source_files.py
    ];
  };
in
  pkgs.writeShellApplication {
    name = "update";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      findutils
      gitMinimal
      jq
      nix
      python3
    ];
    text = ''
      exec ${pkgs.bash}/bin/bash ${runtime}/update.sh \
        ${policyFile} ${imageQuery} "$@"
    '';
    meta = {
      description = "Maintain repository flake inputs, external source pins and container images";
      mainProgram = "update";
      platforms = pkgs.lib.platforms.unix;
    };
  }
