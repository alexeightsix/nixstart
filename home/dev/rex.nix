# Rex, Superlogical's terminal multiplexer: the `rex` command plus a personal
# Rex server as a systemd user service, for the Mac and iPhone clients to
# attach to over SSH. Superlogical has no Linux client yet, so the desktop
# client is the Windows one under Wine (rex-wine, below).
{ inputs, pkgs, ... }:
{
  imports = [
    inputs.rex.homeManagerModules.default
    inputs.rex-wine.homeModules.default
  ];

  programs.rex = {
    enable = true;
    # The guard is added through home-manager's programs.ssh, which would take
    # over ~/.ssh/config. Without it the server simply doesn't claim the
    # xterm-rex TERM, so nothing breaks over ssh.
    sshGuard = false;
  };

  services.rex.enable = true;

  # The Windows client under Wine, on this server: `rex-wine`, or "Rex (Windows)"
  # in the launcher. The vm appears as a second machine because it is saved as a
  # host on this server (`rex hosts add vm ssh://vm@vm`), so the app needs no ssh.
  # x86_64 only: Wine runs the x86 Windows client, so not on utm (aarch64).
  programs.rex-wine = {
    enable = pkgs.stdenv.hostPlatform.isx86_64;
    # 0.1.1-preview.61; rex-wine pins an older build. Add it to the store once with
    # `nix run github:b0o/rex-wine-flake#fetch-app -- --as-is <installer.exe>`.
    # shortcut: pinned by hash; drop app.* once rex-wine pins preview.61 or newer.
    app = {
      hash = "sha256-/e/YjGB94HaGCJJwz84KEpAsp5EiXYvIpq6XSU9G4WI=";
      version = "0.1.1-preview.61";
    };
    defaultShell = "zsh";
    settings."client.label" = "laptop";
    # Written only when the prefix has no config.ini yet.
    initialConfig = builtins.readFile ../../dotfiles/rex/config.ini;
    # Its Include needs home-manager's programs.ssh, which nixstart leaves off;
    # ~/.ssh/config sets no ControlMaster, and ssh hosts go through the server.
    ssh.disableMultiplexing = false;
  };
}
