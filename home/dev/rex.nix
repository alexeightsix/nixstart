# Rex, Superlogical's terminal multiplexer: the `rex` command plus a personal
# Rex server as a systemd user service, for the Mac and iPhone clients to
# attach to over SSH. Superlogical has no Linux client yet, so there is
# nothing here for the launcher to open.
{ inputs, ... }:
{
  imports = [ inputs.rex.homeManagerModules.default ];

  programs.rex = {
    enable = true;
    # The guard is added through home-manager's programs.ssh, which would take
    # over ~/.ssh/config. Without it the server simply doesn't claim the
    # xterm-rex TERM, so nothing breaks over ssh.
    sshGuard = false;
  };

  services.rex.enable = true;
}
