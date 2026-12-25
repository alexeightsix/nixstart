# Mirror the Obsidian vault to the server every 15 minutes, one way, for the
# brief bot (hosts/server/brief.nix reads it from /var/lib/brief/vault).
{ pkgs, ... }:
{
  systemd.user.services.vault-sync = {
    Unit = {
      Description = "Mirror ~/Vaults/Alex to the server for the brief bot";
      After = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.rsync}/bin/rsync -a --delete --exclude .obsidian/ --exclude .trash/ -e '${pkgs.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=10' %h/Vaults/Alex/ root@server:/var/lib/brief/vault/";
      Nice = 10;
    };
  };

  systemd.user.timers.vault-sync = {
    Unit.Description = "Mirror the vault to the server at login and every 15 minutes";
    Timer = {
      OnStartupSec = "2min";
      OnUnitActiveSec = "15min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
