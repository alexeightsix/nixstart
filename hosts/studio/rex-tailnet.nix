# Rex finds the other machines by itself, through Tailscale (packages/rex-tailnet): at login,
# then every 5 minutes, for a machine that was off.
{ config, lib, pkgs, ... }:
let
  user = config.system.primaryUser;
in
{
  launchd.user.agents.rex-tailnet.serviceConfig = {
    ProgramArguments = [ (lib.getExe pkgs.rex-tailnet) ];
    EnvironmentVariables = {
      PATH = "/usr/bin:/bin";
      REX = "/etc/profiles/per-user/${user}/bin/rex";
      TAILSCALE = "/Applications/Tailscale.app/Contents/MacOS/Tailscale";
      USERS = "xps=alex server=server";
    };
    RunAtLoad = true;
    StartInterval = 300;
    StandardErrorPath = "/tmp/rex-tailnet.log";
  };
}
