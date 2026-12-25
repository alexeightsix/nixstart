# Home side of the ~/dev backup (packages/backup-dev): the command, and a
# user timer that runs it at login and every hour after. The control panel's
# Backup tab ($mod+s) shows the runs and starts one on demand.
{ pkgs, ... }:
{
  home.packages = [ pkgs.backup-dev ];

  systemd.user.services.backup-dev = {
    Unit = {
      Description = "Back up ~/dev to the server (rsync, one way)";
      After = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.backup-dev}/bin/backup-dev";
      # Out of the way of whatever the laptop is doing.
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };

  systemd.user.timers.backup-dev = {
    Unit.Description = "Back up ~/dev to the server at login and hourly";
    Timer = {
      # A couple of minutes after login, once the network (and Tailscale) is
      # up, then an hour after each run.
      OnStartupSec = "2min";
      OnUnitActiveSec = "1h";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
