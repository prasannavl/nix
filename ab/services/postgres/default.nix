{pkgs}: {
  compile = import ./policy.nix {lib = pkgs.lib;};
  mkReconciler = import ./reconciler.nix {inherit pkgs;};
}
