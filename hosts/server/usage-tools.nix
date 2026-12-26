# Token spend of the agents that run on the server: agentsview (every agent's
# sessions and cost, with a web UI) and claude-monitor (Claude Code against
# the plan's 5-hour and weekly limits). The laptop has the same pair in
# home/dev/agents.nix.
#
# Standalone on purpose: it takes only pkgs and lib, no flake arguments, and
# the package path is relative to this file. default.nix imports it, not
# tools.nix, so the orbs (which import tools.nix) don't run it too.
{ pkgs, lib, ... }:
let
  agentsview = pkgs.callPackage ../../packages/agentsview { };
  python = pkgs.python3.withPackages (p: [ p.tomli-w ]);
in
{
  environment.systemPackages = [
    agentsview
    pkgs.claude-monitor
  ];

  # agentsview's web UI and session sync for server, on loopback only: 8090,
  # not upstream's 8080. No home-manager, so a system-defined user unit, the
  # way rex is. Reach it from elsewhere with an SSH tunnel:
  #   ssh -L 8090:127.0.0.1:8090 server@server
  # `serve` exits 1 if a persistent server already holds the data dir, so a
  # service manager retries.
  systemd.user.services.agentsview = {
    description = "agentsview: coding-agent sessions and spend, on 127.0.0.1:8090";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "server";
    path = [ pkgs.openssh ]; # it fetches the sessions of the machines below
    serviceConfig = {
      ExecStart = "${lib.getExe agentsview} serve --host 127.0.0.1 --port 8090 --no-browser --no-update-check";
      Restart = "on-failure";
      RestartSec = "10s";
      Nice = 10;
    };
  };

  # The Mac and every orb, also new ones: agentsview fetches their sessions every 5 minutes
  # and keeps them when an orb is gone.
  systemd.user.services.agentsview-hosts = {
    description = "agentsview: which machines it fetches from";
    unitConfig.ConditionUser = "server";
    path = [
      pkgs.systemd
      pkgs.tailscale
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe python} ${./usage-hosts.py}";
    };
  };
  systemd.user.timers.agentsview-hosts = {
    wantedBy = [ "timers.target" ];
    unitConfig.ConditionUser = "server";
    timerConfig = {
      OnStartupSec = "1min";
      OnUnitActiveSec = "2min";
    };
  };
}
