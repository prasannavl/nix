{
  lib,
  pkgs,
  support,
  adapters,
  endpointFor,
  selectEndpoint,
  options,
}: {
  adapter,
  bindings,
  sources ? {},
  eventSources,
  local,
  endpoints ? {},
}: let
  spec = adapters.${adapter};
  endpoint = endpointFor local;
  safeName = name: builtins.stringLength name <= 129 && builtins.match "[a-zA-Z0-9][a-zA-Z0-9_.-]*" name != null;
  selectorsFor = events:
    if events == [] || builtins.elem "*" events
    then ["*"]
    else let
      prefixes = map (lib.removeSuffix "*") (builtins.filter (lib.hasSuffix ".*") events);
      covered = name: builtins.any (p: name != p + "*" && lib.hasPrefix p name) prefixes;
    in
      lib.sort builtins.lessThan (builtins.filter (name: !covered name) (lib.unique events));
  resolve = name: entry: let
    target = selectEndpoint endpoints entry.instance;
    producer = eventSources.${entry.service} or null;
    origin = producer.origin or null;
    site =
      if entry.website == null
      then null
      else sources.${entry.website} or null;
    valid =
      safeName name
      && producer != null
      && producer.protocol == 1
      && producer.transport == "node-diagnostics"
      && builtins.match "[A-Za-z0-9][A-Za-z0-9_.@-]*" producer.unit != null
      && (origin == null || support.httpsOriginHost origin != null)
      # Site attribution must be a producer guarantee, not a collector hostname
      # override or an inference from an HTTP mount.
      && (entry.website == null || (site != null && origin != null && origin == (site.origin or null)))
      && target != null
      && endpoint.valid target
      && spec.valid entry site
      && lib.allUnique entry.properties
      && builtins.length entry.properties <= 16
      && builtins.length entry.selectors <= 64
      && builtins.all (selector: builtins.stringLength selector <= 50) entry.selectors;
  in
    if !valid
    then null
    else {
      inherit name producer;
      inherit (entry) website service properties;
      selectors = selectorsFor entry.selectors;
      dataset = spec.dataset entry;
      endpoint = endpoint.resolve target;
      runtimeSettings = spec.settings entry site // endpoint.resolve target;
    };
  resolved = lib.mapAttrs resolve bindings;
  ready = builtins.filter (binding: binding != null) (builtins.attrValues resolved);
  grouped = lib.groupBy (binding: binding.service) ready;
  preload = service: entries:
    pkgs.writeText "analytics-${adapter}-${service}-events.mjs" ''
      import { subscribeEvents } from "${./event-consumer.mjs}";
      import { createSender } from "${spec.eventModule}";
      ${lib.concatMapStringsSep "\n" (binding: ''
          subscribeEvents(${builtins.toJSON {
            events = binding.selectors;
            inherit (binding) properties;
            label = binding.name;
          }}, createSender(${builtins.toJSON binding.runtimeSettings}));
        '')
        entries}
    '';
in
  assert spec ? eventModule; {
    options = spec.options // options.event;
    assertions =
      lib.mapAttrsToList (name: binding: {
        assertion = binding != null;
        message = "${adapter} event binding ${name}: invalid producer, origin scope, dataset, selector or endpoint.";
      })
      resolved
      ++ [
        {
          assertion = lib.allUnique (map (binding: [binding.producer.unit binding.endpoint binding.dataset]) ready);
          message = "${adapter}: one event binding per producer unit, endpoint and dataset.";
        }
        {
          assertion = lib.allUnique (map (name: eventSources.${name}.unit) (builtins.attrNames grouped));
          message = "${adapter}: one producer identity per native event channel/unit.";
        }
      ];
    preloads = lib.mapAttrs preload grouped;
    feeds = map (binding:
      lib.getAttrs (spec.feedFields or []) binding.runtimeSettings
      // {
        inherit (binding) name website service properties selectors dataset endpoint;
        unit = binding.producer.unit;
        signal = "events";
        collector = adapter;
        delivery = "best-effort";
      }) (builtins.filter (binding: binding.website != null) ready);
  }
