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
    pkgs.antigravity-cli # agy: Gemini 4 Neon; burn (below) reads its state
  ];

  # agentsview's web UI and session sync for server, on the Tailscale address only: http://server:8090,
  # not upstream's 8080. No home-manager, so a system-defined user unit, the
  # way rex is. Reach it from elsewhere with an SSH tunnel:
  #   ssh -L 8090:127.0.0.1:8090 server@server
  # `serve` exits 1 if a persistent server already holds the data dir, so a
  # service manager retries.
  systemd.user.services.agentsview = {
    description = "agentsview: coding-agent sessions and spend, on the tailnet, 100.112.239.6:8090";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "server";
    path = [ pkgs.openssh ]; # it fetches the sessions of the machines below
    serviceConfig = {
      ExecStart = "${lib.getExe agentsview} serve --host 100.112.239.6 --port 8090 --public-url http://server.tailc159c9.ts.net:8090 --no-browser --no-update-check";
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

  # burn (~/dev/burn, github.com/alexeightsix/burn): the live plan limits of Claude, Codex,
  # OpenCode and Grok, with a web UI on the tailnet: http://server.tailc159c9.ts.net:8888.
  # It runs the real claude and codex CLIs, so they refresh their own logins; burn never touches
  # a token. Python and tmux are not otherwise installed on the server.
  systemd.user.services.burn = {
    description = "burn: live agent usage limits, on the tailnet, 100.112.239.6:8888";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "server";
    path = [
      pkgs.python3
      pkgs.tmux
      pkgs.claude-code
      pkgs.codex
      pkgs.antigravity-cli
      pkgs.git
      pkgs.coreutils
    ];
    environment.BURN_ALLOWED_HOSTS = "server.tailc159c9.ts.net,server,100.112.239.6";
    serviceConfig = {
      ExecStart = "${lib.getExe pkgs.python3} /home/server/dev/burn/burn.py serve --bind 100.112.239.6 --port 8888 --no-open";
      WorkingDirectory = "/home/server/dev/burn";
      Restart = "on-failure";
      RestartSec = "10s";
      Nice = 10;
    };
  };
}
