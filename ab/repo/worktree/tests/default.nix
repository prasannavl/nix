{pkgs}: let
  tool = import ../. {pkgs = pkgs;};
in
  pkgs.runCommand "worktree-test" {
    nativeBuildInputs = [tool pkgs.gitMinimal pkgs.python3];
    WORKTREE_HOOK = tool.shellHook;
  } ''
    python3 ${./test_worktree.py}
    touch "$out"
  ''
