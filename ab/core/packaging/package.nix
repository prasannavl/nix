{
  helper,
  scope,
}: {
  wire = helper.wirePassthru;
  installBin = helper.installBin scope.lib;
  check = helper.mkCheck;
  checks = helper.mkChecks;
  withDeps = import ./with-deps.nix {
    inherit (scope) callPackage;
  };
  ops = {
    bundle = helper.mkPackageOpsBundle;
    strip = helper.stripPkgOp;
    collectInputs = helper.collectPkgOpInputs;
    manifest = helper.pkgOpsManifest;
    runtimeInputs = helper.pkgOpsRuntimeInputs;
    supported = helper.isSupportedOnCurrentSystem;
  };
}
