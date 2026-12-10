{
  lib,
  adapters,
  options,
  selectEndpoint,
}: {
  adapter,
  sites,
  endpoints,
}: let
  spec = adapters.${adapter};
  eventsSupported = spec ? eventModule;
  attachmentType = lib.types.submodule {
    options =
      spec.options
      // {
        instance = options.collectorInstance;
        interval =
          options.reader.interval
          // {
            type = lib.types.nullOr options.reader.interval.type;
            default = null;
            description = "Pageview reader interval; null uses the shared default when enabled.";
          };
        inherit (options) readerName;
      }
      // lib.optionalAttrs eventsSupported {
        pageviews = lib.mkEnableOption "checkpointed pageview delivery";
        events = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {options = lib.getAttrs ["service" "selectors" "properties"] options.event;});
          default = {};
          description = "Named application event bindings to this dataset.";
        };
      };
  };
  attachments = lib.concatMap (site:
    lib.mapAttrsToList (name: entry: {
      inherit site name entry;
      endpoint = selectEndpoint endpoints entry.instance;
      reader =
        if entry.readerName == null
        then "${site}.${name}"
        else entry.readerName;
      page = !eventsSupported || entry.pageviews;
    })
    (sites.${site}.bindings.${adapter} or {})) (builtins.attrNames sites);
  validAttachment = a:
    a.endpoint
    != null
    && builtins.match "[a-z][a-z0-9-]*" a.name != null
    && (a.page || (eventsSupported && a.entry.events != {} && a.entry.interval == null && a.entry.readerName == null));
  selected = builtins.filter validAttachment attachments;
  pages = builtins.filter (attachment: attachment.page) selected;
  eventBindings = lib.optionals eventsSupported (lib.concatMap (a:
    lib.mapAttrsToList (name: binding: {
      name = "${a.site}.${a.name}.${name}";
      value =
        (builtins.intersectAttrs spec.options a.entry)
        // binding
        // {
          inherit (a.entry) instance;
          website = a.site;
        };
    })
    a.entry.events)
  selected);
in {
  option = lib.mkOption {
    type = lib.types.attrsOf attachmentType;
    default = {};
    description = "Named ${adapter} attachments to this website.";
  };
  assertions =
    [
      {
        assertion = lib.allUnique (map (a: a.reader) pages);
        message = "${adapter}: website attachments must have distinct reader identities.";
      }
      {
        assertion = lib.allUnique (map (binding: binding.name) eventBindings);
        message = "${adapter}: event attachment names must be distinct.";
      }
    ]
    ++ map (a: {
      assertion = validAttachment a;
      message = "${adapter} binding ${a.site}.${a.name}: select a known endpoint and at least one compatible signal; interval and readerName require pageviews.";
    })
    attachments;
  settings =
    {
      attachedLogImports = lib.listToAttrs (map (a: {
          name = a.reader;
          value =
            (builtins.intersectAttrs spec.options a.entry)
            // a.endpoint
            // {
              website = a.site;
              interval =
                if a.entry.interval == null
                then options.reader.interval.default
                else a.entry.interval;
            };
        })
        pages);
    }
    // lib.optionalAttrs eventsSupported {
      attachedEvents = lib.listToAttrs eventBindings;
    };
}
