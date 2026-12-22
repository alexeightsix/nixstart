{ ... }:
{
  # Read-only SMB share of /mnt/backup for the Windows host (studio), over the
  # Hyper-V NAT only. Windows: net use \\\\192.168.100.10\\backup /user:vm
  services.samba = {
    enable = true;
    openFirewall = true;
    nmbd.enable = false;
    settings = {
      global = {
        "server min protocol" = "SMB3";
        "hosts allow" = "192.168.100. 127.0.0.1";
        "hosts deny" = "0.0.0.0/0";
        "map to guest" = "never";
        "load printers" = "no";
        "disable spoolss" = "yes";
      };
      backup = {
        path = "/mnt/backup";
        "read only" = "yes";
        writable = "no";
        browseable = "yes";
        "valid users" = "vm";
      };
    };
  };
}
