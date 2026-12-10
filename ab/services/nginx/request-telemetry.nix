{lib}: let
  logName = "request-telemetry.jsonl";
  modes = ["off" "metrics" "logs-and-metrics"];
  safeSite = value:
    builtins.isString value
    && builtins.stringLength value <= 253
    && builtins.match "[A-Za-z0-9_.*:-]+" value != null;
  pauseFile = path: "${builtins.dirOf path}/.${builtins.baseNameOf path}.telemetry-paused";
in {
  inherit logName safeSite modes pauseFile;

  # Nginx replaces inherited access_log directives as soon as a server
  # declares one. Keep the original destination only when it was inherited.
  server = {
    accessLog,
    analyticsLog,
    analyticsLanguage ? false,
    browserPagePattern ? null,
    mode,
    site ? null,
    reservedPattern,
    exactHost ? false,
  }: let
    enabled = accessLog && mode != "off";
    metricsOnly = mode == "metrics";
    format =
      if metricsOnly
      then "request_metrics"
      else "request_telemetry";
    guard = lib.optionalString exactHost " if=$request_site_match";
    pageviews = accessLog && analyticsLog != null;
    operational = lib.optional enabled "access_log /var/log/nginx/${logName} ${format}${guard};";
    destinations =
      if !accessLog
      then ["access_log off;"]
      else if pageviews
      then
        if enabled
        then operational
        else ["access_log off;"]
      else lib.optionals enabled (["access_log /var/log/nginx/access.log main;"] ++ operational);
  in
    assert lib.assertMsg (builtins.elem mode modes) "nginx: unknown request telemetry mode"; {
      inherit enabled;
      # Pageview destinations belong to static-serving locations, never to
      # upstream routes merely because they returned HTML.
      staticDirectives = lib.optionalString pageviews (lib.concatStringsSep "\n" (
          ["access_log ${analyticsLog} static_analytics if=$static_analytics_page;"] ++ operational
        )
        + "\n");
      browserDirectives =
        lib.optionalString pageviews (lib.concatStringsSep "
" (
            ["access_log ${analyticsLog} browser_telemetry if=$browser_telemetry_accepted;"] ++ operational
          )
          + "
");
      directives = lib.concatStringsSep "\n" (
        destinations
        ++ lib.optional (enabled && safeSite site) ''set $request_telemetry_site "${site}";''
        ++ lib.optional (exactHost && (enabled || pageviews)) ''
          set $request_site_match 1;
          if ($host != $server_name) { set $request_site_match 0; }
          if ($http_host = "") { set $request_site_match 0; }
        ''
        ++ lib.optional pageviews ''
          # The non-volatile map caches the normalized URI on this first read.
          set $static_analytics_allowed 1;
          if (-f ${pauseFile analyticsLog}) { set $static_analytics_allowed 0; }
          ${lib.optionalString analyticsLanguage "set $static_analytics_language_enabled 1;"}
          ${lib.optionalString exactHost "if ($request_site_match = 0) { set $static_analytics_allowed 0; }"}
          if ($static_analytics_initial_uri ~ "${reservedPattern}") {
              set $static_analytics_allowed 0;
          }
        ''
        ++ lib.optional (pageviews && browserPagePattern != null) ''
          if ($static_analytics_initial_uri ~ '${browserPagePattern}') {
              set $static_analytics_allowed 0;
          }
        ''
      );
    };

  route = route:
    lib.optionalString (route.requestTelemetry or false) ''
      set $request_telemetry_route "${
        if builtins.stringLength route.path <= 256 && builtins.match "/[a-zA-Z0-9_./-]*" route.path != null
        then route.path
        else "backend"
      }";
    '';
}
