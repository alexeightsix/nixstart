# What the VM carries, and nothing else: SSH, Tailscale and Docker (default.nix), the brief
# bot (brief.nix), the Rex server, and the tools below.
{ pkgs, lib, rex, ... }:
let
  rexPkg = rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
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
  ]);

  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";

  # Rex runs in vm's user manager, from boot.
  users.users.vm.linger = true;

  # Rex, for vm: clients attach over SSH. The settings are the ones in Rex's own
  # home-manager module, which would need home-manager here. A changed unit does
  # not restart it, because that ends every session.
  systemd.user.services.rex = {
    description = "Rex Server";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "vm";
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
      Restart = "on-failure";
      RestartSec = "5s";
      KillMode = "mixed";
      OOMPolicy = "continue";
      OOMScoreAdjust = 0;
      Delegate = true;
      DelegateSubgroup = "server";
    };
  };
}
