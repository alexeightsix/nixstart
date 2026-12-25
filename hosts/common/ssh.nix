# `ssh laptop`, `ssh macmini`, `ssh server` and `ssh orb-xyz` from any machine, by
# Tailscale name and with the right user.
{
  programs.ssh.extraConfig = ''
    Host laptop
      User alex
    Host macmini
      User studio
    Host server
      User root
    Host orb-*
      User server
    Host laptop macmini server orb-*
      StrictHostKeyChecking accept-new
  '';
}
