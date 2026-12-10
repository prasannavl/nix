{
  pkgs,
  paths,
  helper,
}: {
  bun = import ./bun {inherit pkgs paths;};
  node.npm = pkgs.buildNpmPackage;
  go = helper.mkGoDerivation;
  python = helper.mkPythonDerivation;
  rust = helper.mkRustDerivation;
  cargoWorkspace = helper.mkCargoWorkspacePackage;
  crane = helper.mkCraneRustPackage;
  trunk = helper.mkTrunkProject;
  shell = helper.mkShellScriptDerivation;

  web = helper.mkWebDerivation;
  staticWeb = helper.mkStaticWebDerivation;
  aggregate = helper.mkAggregateDerivation;
}
