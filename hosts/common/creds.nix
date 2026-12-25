# creds.nix USER: ~/Creds on the laptop and the server (packages/creds): Syncthing as the user,
# set up by the `creds` command. The Mac's is in hosts/macmini/home.nix.
user:
{ pkgs, ... }:
let
  home = "/home/${user}";
in
{
  environment.systemPackages = [ pkgs.creds ];

  services.syncthing = {
    enable = true;
    inherit user;
    group = "users";
    dataDir = home;
    configDir = "${home}/.local/state/syncthing";
    # `creds` adds the machines and the folder.
    overrideDevices = false;
    overrideFolders = false;
  };
}
