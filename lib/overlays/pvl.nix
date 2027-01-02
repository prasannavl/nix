{inputs}: final: prev: let
  inherit (final.stdenv.hostPlatform) system;
  inherit (inputs.p7-borders.packages.${system}) p7-borders;
  inherit (inputs.p7-cmds.packages.${system}) p7-cmds;
  # p7-borders = final.callPackage ../ext/gnome-ext/p7-borders.nix {};
  # p7-cmds = final.callPackage ../ext/gnome-ext/p7-cmds.nix {};
  vimPlugins = final.callPackage ../ext/neovim-plugins {};
  pythonEnv = final.python3.withPackages (ps: with ps; [pip setuptools virtualenv numpy]);
in rec {
  pvl = {
    gnomeExtensions = {inherit p7-borders p7-cmds;};
    vimPlugins = vimPlugins;
    pythonEnv =
      pythonEnv
      // final.lib.optionalAttrs (final.python3.pythonVersion == "3.14") {
        # Sphinx resolves tools/static/search_scorer.js from its working directory.
        doc = pythonEnv.doc.overrideAttrs (_: {
          preBuildSphinx = "cd Doc";
          sphinxRoot = ".";
        });
      };
  };

  # Use stock Niri 26.12 on both releases until 26.11 becomes the default.
  inherit (inputs.nixpkgs-next.legacyPackages.${system}) niri;

  gnomeExtensions =
    prev.gnomeExtensions
    // pvl.gnomeExtensions;
}
