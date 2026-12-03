{
  ab,
  pkgs,
  tailscale,
  source ? (import ./sources.nix).tailscale,
  ...
}:
(tailscale.override {
  # Upstream name; our builder remains version-neutral.
  buildGo127Module = pkgs.unstable.buildGoModule.override {
    go = (ab.toolchains.go {version = source.goVersion;}).pkg;
  };
}).overrideAttrs (finalAttrs: old: {
  version = source.version;

  src = pkgs.fetchFromGitHub {
    owner = "tailscale";
    repo = "tailscale";
    tag = "${source.tagPrefix}${source.version}";
    hash = source.srcHash;
  };

  vendorHash = source.vendorHash;

  # These nixpkgs backports are already in upstream v1.106.3.
  patches = builtins.filter (
    patch:
      !(pkgs.lib.versionAtLeast source.version "1.106.3"
        && builtins.elem (patch.url or null) [
          "https://github.com/tailscale/tailscale/commit/ebbf2d1980466043b3a9a41cbd6d7e50ab2da02b.patch?full_index=1"
          "https://github.com/tailscale/tailscale/commit/a6cffd0a6d11ef8aa3a0ca0ddc15879d0845605d.patch?full_index=1"
        ])
  ) (old.patches or []);

  ldflags =
    builtins.map
    (flag:
      if pkgs.lib.hasPrefix "-X tailscale.com/version." flag
      then
        pkgs.lib.replaceStrings
        [old.version]
        [finalAttrs.version]
        flag
      else flag)
    old.ldflags;
})
