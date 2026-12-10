let
  characters = value: builtins.genList (index: builtins.substring index 1 value) (builtins.stringLength value);
  dnsLabel = "[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?";
  mk = prefix: rec {
    fail = message: throw "${prefix}: ${message}";

    require = condition: message:
      if condition
      then true
      else fail message;

    requireOnly = allowed: value: context: let
      unknown = builtins.filter (name: !builtins.elem name allowed) (builtins.attrNames value);
    in
      require (unknown == []) "${context} has unknown fields: ${builtins.concatStringsSep ", " unknown}";

    mergeUniqueAttrs = context: values:
      builtins.foldl' (acc: value: let
        duplicates = builtins.filter (key: builtins.hasAttr key acc) (builtins.attrNames value);
      in
        assert require (duplicates == []) "${context} duplicates: ${builtins.concatStringsSep ", " duplicates}";
          acc // value)
      {}
      values;

    uniqueStrings = context: values:
      assert require (builtins.isList values) "${context} must be a list";
        builtins.foldl' (result: value:
          assert require (builtins.isString value && value != "") "${context} must contain non-empty strings";
          assert require (!builtins.elem value result) "${context} duplicates ${value}";
            result ++ [value])
        []
        values;
  };
in {
  inherit mk;

  # ASCII case folding for component checks that run without a package set.
  toLower = builtins.replaceStrings (characters "ABCDEFGHIJKLMNOPQRSTUVWXYZ") (characters "abcdefghijklmnopqrstuvwxyz");

  isDnsName = value:
    builtins.isString value
    && builtins.stringLength value <= 253
    && builtins.match "${dnsLabel}([.]${dnsLabel})*" value != null
    && builtins.match "(.+[.])?[0-9]+" value == null;

  isName = value:
    builtins.isString value
    && builtins.stringLength value <= 64
    && builtins.match "[A-Za-z0-9][A-Za-z0-9_-]*" value != null;

  isNonEmptyString = value:
    builtins.isString value && value != "";
}
