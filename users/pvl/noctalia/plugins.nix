{official}: {
  plugins = {
    source = [
      {
        name = "official";
        kind = "path";
        location = "${official}";
        enabled = true;
      }
    ];
    enabled = [
      "noctalia/kaomoji"
      "noctalia/screen_recorder"
      "noctalia/world_clock"
      "noctalia/timer"
    ];
  };
  plugin_settings."noctalia/screen_recorder" = {
    filename_pattern = "recording_%Y%m%d_%H%M%S";
    video_source = "portal";
    resolution = "original";
    frame_rate = 60;
    video_codec = "h264";
    video_quality = "very_high";
    color_range = "limited";
    audio_source = "default_output";
    audio_codec = "opus";
    show_cursor = true;
    copy_to_clipboard = false;
    hide_inactive = false;
    replay_enabled = false;
    replay_duration = 30;
    replay_storage = "ram";
    restore_portal = false;
  };
}
