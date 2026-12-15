{
  pkgs,
  agenix,
  worktree,
  childPackages ? null,
}: let
  inherit (pkgs) lib;
  engine = (import ../ab).core.flake.devShells {inherit lib;};
  rootPackages = [
    pkgs.alejandra
    pkgs.bun
    pkgs.git
    pkgs.jq
    pkgs.nix
    pkgs.nix-output-monitor
    pkgs.nvd
    agenix
    worktree
  ];
  # Resolve completions at activation, not from a captured checkout/store path.
  shellHook = ''
    ${worktree.shellHook}
    if [ -n "''${BASH_VERSION:-}" ] && type complete >/dev/null 2>&1 && type compgen >/dev/null 2>&1; then
      if completion_root="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -f "$completion_root/pkgs/support/bash-completions/load.bash" ]; then
        source "$completion_root/pkgs/support/bash-completions/load.bash"
      fi
      unset completion_root
    fi
  '';
  rustTools = [(pkgs.toolchains.rust null).pkg worktree pkgs.git];
in
  {
    default = engine.mkDefault {inherit pkgs rootPackages shellHook;};
    rust = pkgs.mkShell {
      packages = rustTools;
      shellHook = worktree.shellHook;
    };
  }
  // lib.optionalAttrs (childPackages != null) {
    full = engine.mkFull {inherit pkgs rootPackages childPackages shellHook;};
  }
