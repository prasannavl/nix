{lib}: value: let
  ipv4 = address: let
    octets = lib.splitString "." address;
  in
    if
      builtins.length octets
      == 4
      && builtins.all (octet:
        builtins.match "(0|[1-9][0-9]{0,2})" octet
        != null
        && lib.toInt octet <= 255)
      octets
    then map lib.toInt octets
    else null;
  embedded = builtins.match "([0-9A-Fa-f:]*:)([0-9.]+)" value;
  suffix =
    if embedded == null
    then null
    else ipv4 (builtins.elemAt embedded 1);
  hex = index: lib.toHexString (256 * builtins.elemAt suffix index + builtins.elemAt suffix (index + 1));
  address =
    if suffix == null
    then value
    else "${builtins.head embedded}${hex 0}:${hex 2}";
  parsed = builtins.tryEval (lib.network.ipv6.fromString address).address;
in
  if !builtins.isString value || builtins.hasContext value
  then null
  else if ipv4 value != null
  then value
  else if
    builtins.match "[0-9A-Fa-f:]+" address
    != null
    && lib.hasInfix ":" address
    && builtins.all (group: builtins.stringLength group <= 4) (lib.splitString ":" address)
    && parsed.success
  then parsed.value
  else null
