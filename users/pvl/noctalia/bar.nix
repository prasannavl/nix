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
  tertiary = {color = "tertiary";};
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
    padding = 8;
    widget_spacing = 5;
    font_scale = 1.1;
    shadow = false;
    show_tooltip = false;
    # Only empty space: a bar-wide binding overrides widget actions (e.g. replay).
    dead_zone.actions = workspaceScroll // {middle = "panel-toggle launcher";};
    start = ["launcher" "workspaces" "media"];
    center = ["date" "time" "weekday" "caffeine"];
    end = [
      "privacy"
      "tray"
      "theme_mode"
      "network"
      "bluetooth"
      "recorder"
      "battery"
      "brightness"
      "volume"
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
      pill_scale = 0.75;
      labels_only_when_occupied = false;
      actions = workspaceScroll;
    };
    media = {
      hide_when_idle = true;
      peek = true;
      max_length = 160;
    };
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
    theme_mode = tertiary;
    network = tertiary;
    bluetooth = tertiary;
    recorder = tertiary // {type = "noctalia/screen_recorder:recorder";};
    battery = {
      display_mode = "glyph";
      show_label = false;
      actions.right = "panel-toggle control-center power";
    };
    brightness = tertiary // {show_label = true;};
    volume = tertiary // {show_label = true;};
    notifications = tertiary;
    control-center = {
      glyph = "settings";
      icon_color = "tertiary";
    };
  };
}
