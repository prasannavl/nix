{
  stalwart-cli = {
    kind = "github-release";
    owner = "stalwartlabs";
    repo = "cli";
    tagPrefix = "v";
    version = "2.0.1";
    releases = {
      x86_64-linux = {
        target = "x86_64-unknown-linux-musl";
        hash = "sha256-yNegUlseTssVVU5Kuqyc1MZ1y3HgRvK4iECR6pWOOCc=";
      };
      aarch64-linux = {
        target = "aarch64-unknown-linux-musl";
        hash = "sha256-UO1vt0/M2X1C0MDBiSG5/Ct+qH6zP0lNKoJjrHTT1Pc=";
      };
      x86_64-darwin = {
        target = "x86_64-apple-darwin";
        hash = "sha256-rkFSGMfy8U4zIZ97x+tRg7xF35EEUrTjqJUsGh5P/uY=";
      };
      aarch64-darwin = {
        target = "aarch64-apple-darwin";
        hash = "sha256-UwumP26VMq5XU5Fb9ujSr/WWhx2jtQuiJWDB93/ft40=";
      };
    };
  };
}
