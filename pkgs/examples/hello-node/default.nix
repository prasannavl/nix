{
  pkgs,
  ab,
}: let
  cli = ab.build.node.npm {
    pname = "hello-node";
    version = "0.1.0";

    src = ./.;
    forceEmptyCache = true;
    npmDepsHash = "sha256-eoKSuzf4RFczkr6v1RZo+HyId3HWz5PIRnlJBTgJjHA=";
    dontNpmBuild = true;

    meta = {
      description = "Hello world Node.js example";
      mainProgram = "hello-node";
    };
  };
  tooling = ab.web.devTools {
    src = ./.;
    lintParts = [
      (ab.tasks.node.projectLint pkgs {})
      {
        inputs = [pkgs.nodejs];
        commands = ["node --check index.js"];
      }
    ];
  };
  project = ab.package.wire cli tooling;
in
  ab.package.wire project {
    nixosModule = ab.nixos.service {};
  }
