# The Orbs (hosts/orb): their daemon, and their tabs in Rex.
{ config, inputs, ... }:
let
  user = config.system.primaryUser;
in
{
  imports = [ inputs.orbs.darwinModules.host ];

  services.orbs = {
    enable = true;
    inherit user;
    rex = {
      enable = true;
      command = "/etc/profiles/per-user/${user}/bin/rex";
    };
  };
}
