# Token spend of the agents that run on the VM: agentsview (every agent's
# sessions and cost, with a web UI) and claude-monitor (Claude Code against
# the plan's 5-hour and weekly limits). The laptop has the same pair in
# home/dev/agents.nix.
#
# Standalone on purpose: it takes only pkgs and lib, no flake arguments, so
# /etc/nixos can import it by path as well as tools.nix doing so for the
# flake's vm host. The package path is relative to this file, so it works
# from either.
{ pkgs, lib, ... }:
let
  agentsview = pkgs.callPackage ../../packages/agentsview { };
in
{
  environment.systemPackages = [
    agentsview
    pkgs.claude-monitor
  ];

  # agentsview's web UI and session sync for vm, on loopback only: 8090,
  # since 8080 is taken here. No home-manager, so a system-defined user unit,
  # the way rex is. Reach it from elsewhere with an SSH tunnel:
  #   ssh -L 8090:127.0.0.1:8090 vm
  # `serve` exits 1 if a persistent server already holds the data dir, so a
  # service manager retries.
  systemd.user.services.agentsview = {
    description = "agentsview: coding-agent sessions and spend, on 127.0.0.1:8090";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "vm";
    serviceConfig = {
      ExecStart = "${lib.getExe agentsview} serve --host 127.0.0.1 --port 8090 --no-browser --no-update-check";
      Restart = "on-failure";
      RestartSec = "10s";
      Nice = 10;
    };
  };
}
