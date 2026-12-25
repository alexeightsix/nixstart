# The Orb machines' tabs in Rex (hosts/orb/watch.lua) and their share of the Mac
# (hosts/orb/pool.py), always running.
{ config, pkgs, ... }:
let
  user = config.system.primaryUser;
in
{
  launchd.user.agents.orb-tabs.serviceConfig = {
    ProgramArguments = [
      "/etc/profiles/per-user/${user}/bin/rex"
      "do"
      "/Users/${user}/nixstart/hosts/orb/watch.lua"
      "--all"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 10;
  };

  launchd.user.agents.orb-pool.serviceConfig = {
    ProgramArguments = [
      "${pkgs.python3}/bin/python3"
      "/Users/${user}/nixstart/hosts/orb/pool.py"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 10;
  };
}
