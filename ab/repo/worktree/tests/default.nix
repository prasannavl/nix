{pkgs}: let
  tool = policy: import ../. {inherit pkgs policy;};
  single = tool {
    cargo.root = ".";
    apps.demo = {
      workspace = "root";
      tauri = "desktop";
    };
  };
  multi = tool {
    cargo = {
      root = ".";
      nested = "desktop";
    };
  };
in
  pkgs.runCommand "worktree-test" {
    nativeBuildInputs = [single pkgs.gitMinimal pkgs.python3];
    WORKTREE_HOOK = single.shellHook;
    MULTI_WORKTREE = pkgs.lib.getExe multi;
  } ''
    python3 ${./test_worktree.py}
    touch "$out"
  ''
