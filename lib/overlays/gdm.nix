_: _final: prev: {
  gdm = prev.gdm.overrideAttrs (old: {
    postPatch =
      (old.postPatch or "")
      + ''
        substituteInPlace common/gdm-common.h \
          --replace-fail '#define REGISTER_DISPLAY_TIMEOUT 10' '#define REGISTER_DISPLAY_TIMEOUT 3'
      '';
  });
}
