{logo}: let
  workspaceScroll = {
    scroll_up = "workspace-switch prev";
    scroll_down = "workspace-switch next";
  };
  clock = format: color: {
    inherit format color;
    type = "clock";
    font_family = "Sans Serif";
  };
  group = id: padding: members: {
    inherit id padding members;
    widget_spacing = 16;
  };
  capsule = {
    capsule = true;
    capsule_padding = 16;
  };
  tertiary = {color = "tertiary";};
  level =
    tertiary
    // {
      show_label = true;
      glyph_position = "after";
    };
in {
  bar.main = {
    position = "top";
    # Attached panels inherit this even with solid panel transparency.
    background_opacity = 1.0;
    compositor_blur = false;
    thickness = 38;
    radius = 0;
    margin_edge = 0;
    margin_ends = 0;
    padding = 4;
    widget_spacing = 5;
    font_scale = 1.1;
    shadow = false;
    show_tooltip = false;
    # Only empty space: a bar-wide binding overrides widget actions (e.g. replay).
    dead_zone.actions = workspaceScroll // {middle = "panel-toggle launcher";};
    # Keep the editor's group and widget IDs for existing settings overrides.
    capsule_group = [
      {
        id = "g1";
        members = ["date"];
        padding = 48.0;
      }
      (group "g2" 16.0 ["brightness" "battery" "volume"])
      (group "g3" 16.0 ["bluetooth" "network"])
      (group "g4" 16.0 ["clipboard" "theme_mode" "recorder"])
      (group "g5" 17.0 ["notifications" "control-center"])
      (group "g6" 16.0 ["launcher" "workspaces"])
    ];
    start = ["group:g6" "media"];
    center = ["bar" "group:g1" "caffeine"];
    end = ["privacy" "tray" "group:g4" "group:g3" "group:g2" "group:g5"];
  };

  widget = {
    launcher = {
      custom_image = logo;
      custom_image_colorize = true;
      icon_color = "tertiary";
    };
    workspaces =
      capsule
      // {
        focused_color = "error";
        empty_color = "on_surface_variant";
        style = "minimal";
        separator = " ";
        active_pill_size = 1.0;
        pill_scale = 1.0;
        labels_only_when_occupied = false;
        actions = workspaceScroll;
      };
    media =
      capsule
      // {
        capsule_border_width = 1.5;
        hide_when_idle = true;
        peek = true;
        max_length = 160;
      };
    bar = capsule // {type = "noctalia/world_clock:bar";};
    date = clock "%Y-%m-%d %H:%M:%S" "primary" // {anchor = true;};
    time = clock "%H:%M:%S" "error" // {anchor = true;};
    weekday = clock "%a, %b %-d" "primary";
    caffeine = tertiary // capsule;
    clipboard = capsule // {type = "clipboard";};
    privacy = {
      capsule = true;
      capsule_padding = 8;
      hide_inactive = false;
      icon_spacing = 4;
      active_color = "tertiary";
      inactive_color = "on_surface_variant";
    };
    tray = {
      capsule = false;
      glyph_position = "after";
      peek = true;
      scale = 1.2;
    };
    theme_mode = tertiary;
    network = tertiary;
    bluetooth = tertiary // {scale = 1.2;};
    recorder =
      tertiary
      // {
        type = "noctalia/screen_recorder:recorder";
        custom_label = " ";
        scale = 1.2;
      };
    battery = {
      display_mode = "graphic";
      show_label = true;
      actions.right = "panel-toggle control-center power";
    };
    brightness = level;
    volume = level;
    notifications = tertiary;
    control-center = {
      font_scale = 1.13;
      glyph = "settings";
      icon_color = "tertiary";
    };
  };
}
