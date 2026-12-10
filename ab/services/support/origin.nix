{lib}: value: let
  match =
    if builtins.isString value && !builtins.hasContext value
    then builtins.match "https://([a-z0-9.-]+)(:([0-9]{1,5}))?" value
    else null;
  host =
    if match == null
    then ""
    else builtins.head match;
  port =
    if match == null
    then null
    else builtins.elemAt match 2;
  labels = lib.splitString "." host;
  validLabel = label:
    builtins.stringLength label
    <= 63
    && builtins.match "[a-z0-9]([a-z0-9-]*[a-z0-9])?" label != null;
  ipv4 =
    builtins.length labels
    == 4
    && builtins.all (label:
      builtins.match "(0|[1-9][0-9]{0,2})" label
      != null
      && lib.toInt label <= 255)
    labels;
  # Do not accept alternate numeric host spellings (WHATWG canonicalizes them).
  dns =
    builtins.all validLabel labels
    && builtins.match "[0-9]+|0x[0-9a-f]*" (lib.last labels) == null;
in
  if
    match
    == null
    || builtins.stringLength host > 253
    || !(ipv4 || dns)
    || (port != null && (builtins.match "[1-9][0-9]{0,4}" port == null || lib.toInt port > 65535 || port == "443"))
  then null
  else {
    inherit host port;
    authority = host + lib.optionalString (port != null) ":${port}";
    origin = value;
  }
