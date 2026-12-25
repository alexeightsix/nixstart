# `ssh laptop`, `ssh macmini`, `ssh server` and `ssh orb-xyz` from any machine, by
# Tailscale name and with the right user. `healthcheck` tries them all.
{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.healthcheck ];

  programs.ssh.extraConfig = ''
    Host laptop
      User alex
    Host macmini
      User studio
    Host server
      User root
    Host laptop macmini server
      StrictHostKeyChecking accept-new
    # A new Orb can have an old one's name. Tailscale already proves which machine it is.
    Host orb-*
      User server
      StrictHostKeyChecking no
      UserKnownHostsFile /dev/null
      LogLevel ERROR
  '';
}
