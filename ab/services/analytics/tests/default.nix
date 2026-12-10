{pkgs}: {
  pageLogs =
    pkgs.runCommand "abird-goatcounter-log-import" {
      nativeBuildInputs = [pkgs.python3 pkgs.logrotate];
    } ''
      PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=${../.} python3 -m unittest discover -s ${../.}/tests -p test_import_logs.py -v
      touch "$out"
    '';
  events = pkgs.runCommand "abird-umami-website-events" {} ''
    ${pkgs.nodejs_24}/bin/node --test ${../.}/tests/events.test.mjs
    ${pkgs.lib.getExe pkgs.bun} test ${../.}/tests/events.test.mjs
    touch "$out"
  '';
}
