{
  pkgs,
  buildBun,
  installBin,
}: {
  db = import ./db {pkgs = pkgs;};
  target = import ./targets {inherit pkgs buildBun installBin;};
}
