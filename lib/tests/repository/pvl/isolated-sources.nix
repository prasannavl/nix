let
  ab = ../../../../ab;
  extract = name: path:
    builtins.path {
      inherit name path;
      filter = path: type: type != "directory" || builtins.baseNameOf path != "tests";
    };
in {
  registry = extract "ab-registry-isolated" ab;
  component = name: extract "ab-${name}-isolated" (ab + "/${name}");

  # Fixtures are separate caller inputs; copy their entire tree.
  fixture = name:
    builtins.path {
      name = "ab-${name}-fixture";
      path = ab + "/tests/fixtures/${name}";
    };
}
