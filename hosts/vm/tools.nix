# What the VM carries, and nothing else: SSH, Tailscale and Docker (default.nix), the brief
# bot (brief.nix), the Rex server, and the tools below.
{ pkgs, lib, rex, ... }:
let
  rexPkg = rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  # Claude Code without its alsa-lib LD_LIBRARY_PATH leaking into the processes
  # it starts (packages/claude-code). The laptop gets the same via overlays.nix.
  claude-code = pkgs.callPackage ../../packages/claude-code { };
in {
  # agentsview and claude-monitor, and agentsview's service. A module of its
  # own so /etc/nixos can import it too.
  imports = [ ./usage-tools.nix ];

  # The Hyper-V console logs in as vm: the way in when the network is down.
  services.getty.autologinUser = "vm";

  environment.systemPackages = [ rexPkg claude-code ] ++ (with pkgs; [
    rsync # the laptop's backup runs it here
    rustc cargo gcc # gcc: Rust links with it
    gnumake
    bun nodejs # npm comes with nodejs
    neovim # no config
    git uv # for brief (brief.nix), with claude-code above: its summaries, and working on it
  ]);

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
