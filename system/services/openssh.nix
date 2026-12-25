# Key-only SSH.
{ lib, ... }:
{
  services.openssh = {
    enable = true;
    # Reached over tailscale0 and the LAN, both already allowed in
    # system/core/networking.nix; not from the internet.
    openFirewall = false;
    settings = {
      PasswordAuthentication = lib.mkDefault false;
      # The other way to be asked for a password.
      KbdInteractiveAuthentication = lib.mkDefault false;
      PermitRootLogin = lib.mkDefault "no";
    };
  };
}
