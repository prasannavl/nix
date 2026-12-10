{
  lib,
  httpsOriginHost,
  parseIpAddress,
}: let
  parseUpstreamHost = value: let
    # Normalize for comparison while preserving the caller's original address.
    match =
      if builtins.isString value && !builtins.hasContext value
      then builtins.match "([A-Za-z0-9.-]+|[[]([0-9A-Fa-f:.]+)[]])(:([1-9][0-9]{0,4}))?" value
      else null;
    host = builtins.head match;
    ipv6 = builtins.elemAt match 1;
    port = builtins.elemAt match 3;
  in
    if match == null || (port != null && lib.toInt port > 65535)
    then null
    else if ipv6 == null
    then httpsOriginHost ("https://" + lib.toLower (lib.removeSuffix "." host))
    else if lib.hasInfix ":" ipv6
    then parseIpAddress ipv6
    else null;
  validUpstream = value: let
    host = parseUpstreamHost value;
  in
    host != null && !(builtins.elem host ["0.0.0.0" "0:0:0:0:0:0:0:0" "0:0:0:0:0:ffff:0:0"]);
  isLoopbackUpstream = upstream: let
    host = parseUpstreamHost upstream;
  in
    host
    != null
    && (
      host
      == "localhost"
      || lib.hasSuffix ".localhost" host
      || builtins.match "127\\.[0-9]+\\.[0-9]+\\.[0-9]+" host != null
      || host == "0:0:0:0:0:0:0:1"
      || builtins.match "0:0:0:0:0:(0|ffff):7f[0-9a-f]{2}:[0-9a-f]+" host != null
    );
in {
  inherit parseUpstreamHost validUpstream isLoopbackUpstream;
}
