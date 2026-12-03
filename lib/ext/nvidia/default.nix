{kernelPackages}: let
  source = (import ./sources.nix).nvidia;
in
  kernelPackages.nvidiaPackages.mkDriver {
    inherit (source) version sha256_64bit openSha256 settingsSha256 persistencedSha256;
    # nvidia-settings/persistenced tags lag the driver tag; null -> same as driver
    settingsVersion = source.settingsVersion or null;
    persistencedVersion = source.persistencedVersion or null;
  }
