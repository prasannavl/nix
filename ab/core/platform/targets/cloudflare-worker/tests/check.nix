{
  lib,
  buildWithWrangler,
}: {
  name,
  site,
  fixtures,
  test,
  nativeBuildInputs ? [],
}:
buildWithWrangler {
  inherit site nativeBuildInputs;
  pname = "${name}-worker-test";
  src = site.bunDepsSrc;
  env.CI = "1";
  buildPhase = ''
    runHook preBuild
    mkdir -p tests/fixtures
    cp ${./packaged-worker.mjs} tests/fixtures/packaged-worker.mjs
    cp ${./postgres.mjs} tests/fixtures/postgres.mjs
    cp ${test} tests/worker.mjs
    bun tests/worker.mjs ${lib.escapeShellArgs fixtures}
    runHook postBuild
  '';
  installPhase = ''touch "$out"'';
}
