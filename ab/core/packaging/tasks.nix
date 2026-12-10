{helper}: {
  nix = {
    fmt = helper.alejandraFmt;
    fmtCheck = helper.alejandraCheck;
  };
  deno = {
    fmt = helper.denoFmt;
    fmtCheck = helper.denoFmtCheck;
  };
  node = {
    fmt = helper.biomeFmt;
    fmtCheck = helper.biomeFmtCheck;
    lint = helper.biomeLint;
    lintFix = helper.biomeLintFix;
    projectFmt = helper.projectFmtBiome;
    projectFmtCheck = helper.projectCheckFmtBiome;
    projectLint = helper.projectLintBiome;
    projectLintFix = helper.projectLintFixBiome;
  };
  python = {
    fmt = helper.ruffFmt;
    fmtCheck = helper.ruffFmtCheck;
    lint = helper.ruffLint;
    lintFix = helper.ruffLintFix;
    projectFmt = helper.projectFmtRuff;
    projectFmtCheck = helper.projectCheckFmtRuff;
    projectLint = helper.projectLintRuff;
    projectLintFix = helper.projectLintFixRuff;
  };
  go = {
    fmt = helper.goFmt;
    fmtCheck = helper.goFmtCheck;
    lint = helper.goLint;
    test = helper.goTest;
    projectFmt = helper.projectFmtGo;
    projectFmtCheck = helper.projectCheckFmtGo;
    projectLint = helper.projectLintGo;
    projectTest = helper.projectTestGo;
  };
  rust = {
    fmt = helper.rustFmt;
    test = helper.rustTest;
    clippy = helper.rustClippy;
    projectFmt = helper.projectFmtRust;
    projectLintFix = helper.projectLintFixRust;
  };
  shell = {
    fmt = helper.shfmtFmt;
    fmtCheck = helper.shfmtCheck;
    projectLint = helper.projectLintShell;
  };
}
