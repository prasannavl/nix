{
  users,
  accountsLib,
  ...
}: {
  users = {
    name = "users";
    users =
      accountsLib.userFilter {
        isActive = true;
        hasMail = true;
        id = true;
      }
      users;
  };
}
