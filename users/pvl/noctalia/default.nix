{
  nixos = {...}: {
    xdg.sounds.enable = true;
  };

  home = {
    inputs,
    lib,
    pkgs,
    ...
  }: let
    wm = import ../wm/services.nix {};
    terminal = import ../wm/terminal.nix {pkgs = pkgs;};
    outputs = import ../wm/outputs.nix;
    logo = "${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg";
    power = shortcut: action: {
      inherit shortcut action;
      countdown_seconds = 10;
    };
    systemAction = shortcut: label: glyph: verb:
      power shortcut "command"
      // {
        inherit label glyph;
        command = "${pkgs.systemd}/bin/systemctl ${verb}";
      };
  in {
    imports = [inputs.noctalia.homeModules.default];

    programs.noctalia = {
      enable = true;
      systemd.enable = true;
      extraPackages = with pkgs; [gpu-screen-recorder slurp ddcutil];
      customPalettes.Monochrome = import ./colorscheme.nix;

      settings =
        (import ./bar.nix {logo = logo;})
        // (import ./plugins.nix {official = inputs.noctalia-plugins;})
        // {
          accessibility.ui_scale = 1.15;
          shell = {
            setup_wizard_enabled = false;
            niri_overview_type_to_launch_enabled = true;
            niri_overview_close_on_launch_enabled = true;
            font_family = "Noto Sans";
            corner_radius_scale = 0.75;
            button_borders = false;
            card_borders = false;
            input_borders = false;
            popup_borders = false;
            popup_shadows = false;
            animation = {
              enabled = false;
              speed = 0.1;
            };
            shadow.alpha = 0.0;
            clipboard_enabled = true;
            clipboard_auto_paste = "off";
            panel = {
              transparency_mode = "solid";
              shadow = false;
              launcher_placement = "attached";
              launcher_position = "top_center";
              open_near_click_launcher = true;
              control_center_placement = "attached";
              open_near_click_control_center = true;
              session_placement = "attached";
              session_position = "top_right";
            };
            launcher = {
              auto_paste = "off";
              search_position = "top";
              show_app_actions = true;
              show_icons = true;
              pinned = [
                "Alacritty"
                "google-chrome"
                "code"
                "org.gnome.Nautilus"
                "chatgpt"
                "org.gnome.Calendar"
                "org.gnome.clocks"
                "org.gnome.Characters"
                "org.gnome.Calculator"
              ];
            };
            session = {
              grid = true;
              grid_columns = 4;
              actions = [
                (power "1" "lock")
                (power "2" "suspend")
                (systemAction "3" "Hibernate" "moon" "hibernate")
                (power "4" "reboot")
                (power "5" "logout")
                (power "6" "shutdown")
                (power "7" "reboot_uefi")
                (systemAction "8" "Userspace reboot" "refresh" "soft-reboot")
              ];
            };
          };

          theme = {
            source = "custom";
            custom_palette = "Monochrome";
            mode = "dark";
          };
          wallpaper = {
            enabled = false;
            directory = "~/Pictures/Wallpapers";
          };
          backdrop.enabled = false;
          desktop_widgets.enabled = false;
          # Swayidle and the compositor shortcuts use Swaylock.
          lockscreen = {
            enabled = false;
            lock_before_suspend = false;
            transition = [];
          };
          lockscreen_widgets = {
            enabled = false;
            schema_version = 2;
            # Keep model-specific defaults for users who re-enable the lockscreen.
            widget = lib.genAttrs [outputs.l5.model outputs.lg-uw3840.model] (output: {
              output = output;
              type = "login_box";
              settings.layout = "compact";
              # v5 scales the saved center from this reference size per output.
              placement_width = 100;
              placement_height = 100;
              cx = 50;
              cy = 90;
            });
          };
          dock = {
            enabled = true;
            position = "top";
            auto_hide = true;
            auto_hide_reveal_delay_ms = 0;
            reserve_space = false;
            margin_edge = 0;
            icon_size = 48;
            shadow = false;
            compositor_blur = false;
            pinned = [
              "Alacritty"
              "org.gnome.Nautilus"
              "google-chrome"
              "code"
              "org.gnome.Calendar"
              "org.gnome.clocks"
              "chatgpt"
            ];
            # Sway can report windows before assigning an output.
            active_monitor_only = false;
            show_running = true;
            show_dots = true;
            show_instance_count = false;
            launcher_position = "start";
            launcher_custom_image = logo;
            launcher_custom_image_colorize = true;
          };
          calendar = {
            enabled = true;
            dedupe_events = true;
          };
          control_center = import ./control-center.nix;
          location.auto_locate = true;
          weather.enabled = true;
          brightness.enable_ddcutil = true;
          notification = {
            background_opacity = 0.8;
            position = "top_right";
            keep_dismissed_in_history = false;
            group_by_app = true;
            history_retention_hours = 96;
            # v4 suppressed duplicate sounds for apps that play their own.
            filter = lib.genAttrs ["discord" "firefox" "chrome" "chromium" "edge"] (match: {
              match = match;
              play_sound = false;
            });
          };
          osd = {
            position = "top_right";
            kinds.privacy = false;
          };
          audio = {
            enable_overdrive = true;
            enable_sounds = true;
            enable_notification_sounds = true;
            enable_volume_sounds = true;
            enable_power_sounds = true;
            enable_screenshot_sounds = false;
          };
        };
    };

    # Keep upstream's wrapped ExecStart, readiness and restart triggers, but
    # wait for the selected compositor's display rather than graphical-session.
    systemd.user.services.noctalia = {
      Unit = {
        PartOf = lib.mkForce (wm.allReadyTargets ++ wm.sessionTargets);
        After = lib.mkForce wm.allReadyTargets;
        Before = lib.mkForce [];
      };
      Service = {
        Environment = ["TERMINAL=${terminal.bin}"];
        RestartSec = 1;
      };
      Install.WantedBy = lib.mkForce wm.allReadyTargets;
    };
  };
}
