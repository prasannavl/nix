{
  lib,
  paths,
}: let
  httpsOrigin = import ./origin.nix {inherit lib;};
  httpsOriginHost = value: let
    parsed = httpsOrigin value;
  in
    if parsed == null
    then null
    else parsed.host;
  parseIpAddress = import ./ip-address.nix {inherit lib;};
  upstream = import ./upstream.nix {inherit lib httpsOriginHost parseIpAddress;};
in {
  inherit (paths) isRuntimePath;
  inherit httpsOrigin httpsOriginHost parseIpAddress;
  inherit (upstream) parseUpstreamHost validUpstream isLoopbackUpstream;
  privateIPv4Type = import ./private-ipv4.nix {inherit lib;};
  userService = import ./user-service.nix;
}
