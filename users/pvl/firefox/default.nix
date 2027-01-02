{
  nixos = {...}: {
    programs.firefox.enable = true;
  };

  home = {...}: {
    programs.firefox = {
      enable = true;
      configPath = ".mozilla/firefox";
      profiles.default.settings."general.smoothScroll" = false;
    };
  };
}
