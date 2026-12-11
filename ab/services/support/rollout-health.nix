{
  config,
  lib,
  ...
}: let
  serviceOption = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      options.rolloutHealth = lib.mkOption {
        type = lib.types.enum ["blocking" "advisory" "ignore"];
        default = "blocking";
        description = ''
          Post-switch health for incidental service observations. Advisory warns
          on failure or transition; ignore logs failures without a warning and
          leaves transitions alone. Non-blocking user services require one literal ConditionUser.
        '';
      };
    });
  };
  userScope = service: let
    user = service.unitConfig.ConditionUser or null;
  in
    assert lib.assertMsg (builtins.isString user && builtins.match "[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}" user != null && builtins.match "[0-9]+" user == null)
    "${service.name}: rollout health requires one literal ConditionUser name."; "user/${user}";
  markers = scope: units: let
    selected = lib.filterAttrs (_: service: service.rolloutHealth != "blocking" && service.enable) units;
    unitChar = ''([A-Za-z0-9_.:-]|\\x[0-9A-Fa-f]{2})'';
    marker = _: service: let
      unit = service.name;
    in
      assert lib.assertMsg (builtins.match "${unitChar}+(@${unitChar}+)?[.]service" unit != null && !lib.hasPrefix "." unit && builtins.stringLength unit <= 255)
      "${unit}: rollout health requires an exact service, not a template or pattern.";
        lib.nameValuePair "abird/fleet/rollout-health/${service.rolloutHealth}/${scope service}/${unit}" {text = "";};
  in
    lib.mapAttrs' marker selected;
in {
  options.systemd = {
    services = serviceOption;
    user.services = serviceOption;
  };
  config.environment.etc = markers (_: "system") config.systemd.services // markers userScope config.systemd.user.services;
}
