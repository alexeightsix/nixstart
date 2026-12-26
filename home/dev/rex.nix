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

  # The other machines' Rex servers, over SSH (hosts/common/ssh.nix) and Tailscale.
  xdg.configFile."rex/init.lua".text = ''
    rex.host{ label = "studio", endpoint = "ssh://studio@studio" }
    rex.host{ label = "server", endpoint = "ssh://server@server" }
    require("orbs")
  '';
  home.packages = [
    pkgs.rex-float # where agents ask you for something
    pkgs.workspace # `workspace up`, as on the Mac
  ];

  # The Orbs in the menu, for the machine whose session is in front. rex-wine runs the
  # actions of this server's init.lua. system/services/orbs.nix has the package.
  xdg.configFile."rex/orbs.lua".source = ../../shared/dotfiles/rex/orbs.lua;

  # The Windows client under Wine, on this server: `rex-wine`, or "Rex (Windows)"
  # in the launcher. studio and server appear as machines because they are hosts of
  # this server (init.lua above), so the app needs no ssh.
  programs.rex-wine = {
    enable = true;
    # 0.1.1-preview.61; rex-wine pins an older build. Add it to the store once with
    # `nix run github:b0o/rex-wine-flake#fetch-app -- --as-is <installer.exe>`.
    # shortcut: pinned by hash; drop app.* once rex-wine pins preview.61 or newer.
    app = {
      hash = "sha256-/e/YjGB94HaGCJJwz84KEpAsp5EiXYvIpq6XSU9G4WI=";
      version = "0.1.1-preview.61";
    };
    defaultShell = "zsh";
    settings."client.label" = "xps";
    # Written only when the prefix has no config.ini yet.
    initialConfig = builtins.readFile ../../shared/dotfiles/rex/config.ini;
    # Its Include needs home-manager's programs.ssh, which nixstart leaves off;
    # ~/.ssh/config sets no ControlMaster, and ssh hosts go through the server.
    ssh.disableMultiplexing = false;
  };
}
