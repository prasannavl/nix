{
  renderDevice ? "/dev/dri/zrender-default",
  drmDevices ? "/dev/dri/zcard-default",
}: {...}: {
  # No ibus Wayland IM frontend: it breaks keyboard focus for niri/sway
  # clients (dropped keys after failed input-context creation) and no engine
  # is installed. See
  # .agents/docs/notes/hosts/pvl-a1-ibus-wayland-focus-2026-12.md
  programs.sway = {
    enable = true;
    wrapperFeatures.gtk = true;
    extraOptions = ["--unsupported-gpu"];
    extraSessionCommands = ''
      export XDG_CURRENT_DESKTOP="sway"
      export XDG_SESSION_DESKTOP="sway"
      export DESKTOP_SESSION="sway"
      export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"
      export WLR_RENDER_DRM_DEVICE="${renderDevice}"
      export WLR_DRM_DEVICES="${drmDevices}"
    '';
  };
  programs.niri.enable = true;
}
