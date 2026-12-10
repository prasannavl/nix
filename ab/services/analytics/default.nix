{
  lib,
  pkgs,
  support,
  websites,
}: let
  adapters = import ./adapters {
    inherit lib support collectorModule;
  };
  options = import ./options.nix {inherit lib support;};
  endpoints = import ./endpoint.nix {inherit lib support;};
  endpointFor = endpoints.forLocal;
  selectEndpoint = endpoints.select;
  readerRuntime = {
    # Existing deployments retain the same systemd identities and v1 cursors.
    defaultNamespace = "abird";
    checkNamespace = value:
      lib.assertMsg (builtins.isString value && builtins.match "[A-Za-z0-9][A-Za-z0-9_.-]{0,62}" value != null)
      "Analytics namespace must be a unit-safe path component of at most 63 characters.";
    pythonPath = pkgs.writeTextDir "log_reader.py" (builtins.readFile ./log_reader.py);
  };
  resolveInstances = import ./instances.nix {inherit lib support adapters options;};
  resolveWebsiteAttachments = import ./website-attachments.nix {inherit lib adapters options selectEndpoint;};
  resolveImports = import ./imports.nix {inherit lib pkgs support adapters endpointFor options readerRuntime;};
  resolveEvents = import ./events.nix {inherit lib pkgs support adapters endpointFor options selectEndpoint;};
  collectorModule = import ./collector-module.nix {
    inherit lib websites adapters endpoints resolveWebsiteAttachments resolveImports resolveEvents;
    collectorOptions = options;
  };
in {
  inherit adapters options resolveInstances resolveWebsiteAttachments resolveImports resolveEvents;
  dashboardIndex = import ./dashboard.nix {inherit lib pkgs;};
  endpoint = endpointFor;
  namedEndpoints = endpoints.named;
  instancesModule = import ./instances-module.nix {inherit lib adapters websites resolveInstances;};
  maintenance = import ./maintenance.nix {
    inherit lib pkgs support readerRuntime;
    inherit (options) retention;
  };
  checks = import ./tests {inherit pkgs;};
}
