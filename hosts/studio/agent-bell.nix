# What waits for you in Rex, such as a permission prompt, on this Mac and on its hosts:
# in the menu bar, and as a notification (packages/agent-bell).
{ config, lib, pkgs, ... }:
let
  user = config.system.primaryUser;
in
{
  launchd.user.agents.agent-bell.serviceConfig = {
    ProgramArguments = [ (lib.getExe pkgs.agent-bell) ];
    EnvironmentVariables = {
      PATH = "/usr/bin:/bin";
      REX = "/etc/profiles/per-user/${user}/bin/rex";
    };
    RunAtLoad = true;
    KeepAlive = true;
    LimitLoadToSessionType = "Aqua";
    StandardErrorPath = "/tmp/agent-bell.log";
  };
}
