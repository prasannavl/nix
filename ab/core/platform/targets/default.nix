{
  pkgs,
  buildBun,
  installBin,
}: {
  cloudflareWorker = import ./cloudflare-worker {inherit pkgs buildBun;};
  # Each Bun executable owns one HTTP listener. nginx can mount several services.
  bunHttp = {
    id = "bunHttp";
    executable = import ./bun-http/executable.nix {inherit pkgs installBin;};
    release = {
      routes,
      assets,
      ...
    }:
      if routes == []
      then assets.root
      else
        assert pkgs.lib.assertMsg (builtins.length routes == 1) "ab.platform.target.bunHttp: select one service per listener";
          (builtins.head routes).entry;
  };
}
