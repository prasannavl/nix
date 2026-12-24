{
  ab,
  repoSource,
}: {
  machineProfiles,
  mkNixosSystem,
  hosts,
  ...
}: let
  systemComponent = ab.system;
  incusImages = ab.runtime.incus.images;
  installer = import ./installer.nix {inherit ab repoSource;};
  installerImages = systemComponent.installer.images {
    inherit hosts mkNixosSystem;
    moduleFor = installer.moduleFor;
  };
  nixbotBase = {
    accounts,
    lib,
    ...
  }: let
    userdata = accounts.users.nixbot;
  in {
    imports = [(import ../users/pvl).core];
    services.nixbot = {
      enable = lib.mkDefault true;
      user.authorizedKeys = lib.mkDefault userdata.sshKeys;
    };
  };
in {
  installer = installerImages;

  incus-lxc-base = incusImages.mkBase {
    inherit mkNixosSystem;
    machineProfile = machineProfiles.incusLxc;
    modules = [nixbotBase];
  };

  incus-vm-base = incusImages.mkBase {
    inherit mkNixosSystem;
    machineProfile = machineProfiles.incusVm;
    modules = [nixbotBase];
  };
}
