# The Orb machines' tabs in Rex: hosts/orb/watch.lua, always running.
{ config, ... }:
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
}
