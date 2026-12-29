# `ssh xps`, `ssh studio`, `ssh server` from any machine, by
# Tailscale name and with the right user. `healthcheck` tries them all.
{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.healthcheck ];

  programs.ssh.extraConfig = ''
    Host xps
      User alex
    Host studio
      User studio
    Host server
      User root
    Host xps studio server
      StrictHostKeyChecking accept-new
  '';
}
