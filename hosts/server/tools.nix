# What the server carries, and nothing else: SSH, Tailscale and Docker (default.nix), the brief
# bot (brief.nix), the Rex server, the tools below and those in shared/tools.json.
{
  pkgs,
  lib,
  inputs,
  ...
}:
let
  rexPkg = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
in
{
  environment.systemPackages = [
    rexPkg
  ]
  ++ (with pkgs; [
    rsync # the laptop's backup runs it here
    rustc
    cargo
    bun
    nodejs # npm comes with nodejs
    claude-code # overlays.nix: without its alsa-lib LD_LIBRARY_PATH leaking into children
    codex # the migrated sessions in ~/.codex: codex resume
    git
    uv # for brief (brief.nix): its summaries, and working on it
    python3 # agents reach for it for one-off scripts and edits; the orbs have it too
  ]);

  # Rex runs in server's user manager, from boot.
  users.users.server.linger = true;

  # Rex, for server: clients attach over SSH. The settings are the ones in Rex's own
  # home-manager module, which would need home-manager here. A changed unit does
  # not restart it, because that ends every session. It restarts whenever it
  # exits and never gives up; rex-watchdog below starts it if it was stopped.
  systemd.user.services.rex = {
    description = "Rex Server";
    wantedBy = [ "default.target" ];
    unitConfig = {
      ConditionUser = "server";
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
    unitConfig.ConditionUser = "server";
    serviceConfig.Type = "oneshot";
    path = [ pkgs.systemd ];
    script = "systemctl --user is-active --quiet rex.service || systemctl --user start rex.service";
  };
  systemd.user.timers.rex-watchdog = {
    wantedBy = [ "timers.target" ];
    unitConfig.ConditionUser = "server";
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "1min";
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
