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
  capsule = id: members: {inherit id members;};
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
    padding = 20;
    widget_spacing = 5;
    font_scale = 1.1;
    shadow = false;
    show_tooltip = false;
    # Only empty space: a bar-wide binding overrides widget actions (e.g. replay).
    dead_zone.actions = workspaceScroll // {middle = "panel-toggle launcher";};
    # Keep the editor's group and widget IDs for existing settings overrides.
    capsule_group = [
      (capsule "g1" ["date"])
      (capsule "g2" ["brightness" "battery" "volume"])
      (capsule "g3" ["bluetooth" "network"])
      (capsule "g4" ["theme_mode" "recorder"])
    ];
    start = ["launcher" "workspaces" "media"];
    center = ["bar" "group:g1" "caffeine"];
    end = [
      "privacy"
      "spacer_2"
      "tray"
      "spacer_3"
      "group:g4"
      "group:g3"
      "group:g2"
      "spacer_5"
      "notifications"
      "control-center"
    ];
  };

  widget = {
    launcher = {
      custom_image = logo;
      custom_image_colorize = true;
      icon_color = "tertiary";
    };
    workspaces = {
      focused_color = "error";
      empty_color = "on_surface_variant";
      style = "minimal";
      capsule = true;
      active_pill_size = 1.0;
      pill_scale = 1.0;
      labels_only_when_occupied = false;
      actions = workspaceScroll;
    };
    media = {
      hide_when_idle = true;
      peek = true;
      max_length = 160;
    };
    bar.type = "noctalia/world_clock:bar";
    date = clock "%Y-%m-%d" "primary";
    time = clock "%H:%M:%S" "error" // {anchor = true;};
    weekday = clock "%a, %b %-d" "primary";
    caffeine = tertiary;
    privacy = {
      hide_inactive = false;
      icon_spacing = 4;
      active_color = "tertiary";
      inactive_color = "on_surface_variant";
    };
    spacer_2.type = "spacer";
    spacer_3.type = "spacer";
    spacer_5.type = "spacer";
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
      glyph = "settings";
      icon_color = "tertiary";
    };
  };
}
