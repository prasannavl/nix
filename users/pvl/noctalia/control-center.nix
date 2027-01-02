{
  calendar = {
    show_week_numbers = true;
    show_events_card = false;
    show_events_location = true;
  };
  # v5 has six slots. Network details live on Wi-Fi's right click.
  shortcuts = map (type: {type = type;}) [
    "wifi"
    "bluetooth"
    "caffeine"
    "dark_mode"
    "nightlight"
    "noctalia/screen_recorder:toggle"
  ];
}
