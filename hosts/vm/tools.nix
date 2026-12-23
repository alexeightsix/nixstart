# What the VM carries, and nothing else: SSH, Tailscale and Docker (default.nix), the brief
# bot (brief.nix), the Rex server, and the tools below.
{ pkgs, lib, rex, ... }:
let
  rexPkg = rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  agentsview = pkgs.callPackage ../../packages/agentsview { }; # no overlay here
in {
  # The Hyper-V console logs in as vm: the way in when the network is down.
  services.getty.autologinUser = "vm";

  environment.systemPackages = [ rexPkg ] ++ (with pkgs; [
    rsync # the laptop's backup runs it here
    rustc cargo gcc # gcc: Rust links with it
    gnumake
    bun nodejs # npm comes with nodejs
    neovim # no config
    claude-code git uv # for brief (brief.nix): its summaries, and working on it
    # Token spend of the agents that run here (as on the laptop, home/dev/agents.nix):
    claude-monitor # Claude Code against the plan's 5-hour and weekly limits
  ]) ++ [
    agentsview # every agent's sessions and cost; served by the unit below
  ];

  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";

  # Rex runs in vm's user manager, from boot.
  users.users.vm.linger = true;

  # Rex, for vm: clients attach over SSH. The settings are the ones in Rex's own
  # home-manager module, which would need home-manager here. A changed unit does
  # not restart it, because that ends every session. It restarts whenever it
  # exits and never gives up; rex-watchdog below starts it if it was stopped.
  systemd.user.services.rex = {
    description = "Rex Server";
    wantedBy = [ "default.target" ];
    unitConfig = {
      ConditionUser = "vm";
      StartLimitIntervalSec = 0;
    };
    restartIfChanged = false;
    environment = {
      TERMINFO_DIRS = "${rexPkg}/share/terminfo:";
      GODEBUG = "";
      REX_CGROUP_DELEGATED = "1";
    };
    serviceConfig = {
      Type = "notify";
      NotifyAccess = "main";
      ExecStart = "${lib.getExe rexPkg} server run";
      Restart = "always";
      RestartSec = "5s";
      KillMode = "mixed";
      OOMPolicy = "continue";
      OOMScoreAdjust = 0;
      Delegate = true;
      DelegateSubgroup = "server";
    };
  };

  # Every minute, start Rex if it isn't running, for example after a manual stop.
  systemd.user.services.rex-watchdog = {
    description = "Start the Rex server if it is not running";
    unitConfig.ConditionUser = "vm";
    serviceConfig.Type = "oneshot";
    path = [ pkgs.systemd ];
    script = "systemctl --user is-active --quiet rex.service || systemctl --user start rex.service";
  };
  systemd.user.timers.rex-watchdog = {
    wantedBy = [ "timers.target" ];
    unitConfig.ConditionUser = "vm";
    timerConfig = { OnBootSec = "1min"; OnUnitActiveSec = "1min"; };
  };

  # agentsview's web UI and session sync for vm, on loopback only: 8090, since
  # 8080 is taken here. No home-manager, so a system-defined user unit, the way
  # rex is. Reach it from elsewhere with an SSH tunnel:
  #   ssh -L 8090:127.0.0.1:8090 vm
  # (`serve` exits 1 if a persistent server already holds the data dir, so a
  # service manager retries; see home/dev/agents.nix.)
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

  # Docker starts at boot, not on first use, and restarts if it dies.
  virtualisation.docker.enableOnBoot = true;
  systemd.services.docker = {
    wantedBy = [ "multi-user.target" ];
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      Restart = lib.mkForce "always";
      RestartSec = "5s";
    };
  };
}
