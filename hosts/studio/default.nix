# studio: Apple Silicon Mac mini, the music machine (Ableton Live) and a daily
# driver, managed with nix-darwin + home-manager. README.md has the setup.
#
# GUI apps come from Homebrew casks through nix-darwin's homebrew module
# (audio.nix, apps.nix): vendors ship signed .app bundles and plug-in
# installers that nixpkgs doesn't carry. Command-line tools come from nixpkgs.
{ config, ... }:
let
  # The short name of the account made in Setup Assistant.
  user = "studio";
in
{
  imports = [
    ./aerospace.nix
    ./agent-bell.nix
    ./apps.nix
    ./capso.nix
    ./audio.nix
    ./burn-bar.nix
    ./macos.nix
    ./neon-usage.nix
    ./orb.nix
    ./rex-tailnet.nix
    ./samsung.nix
    ./tv.nix
    ../common/fonts.nix
    ../common/ssh.nix
    ../common/zsh.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";

  networking = {
    computerName = config.networking.hostName;
    localHostName = config.networking.hostName;
  };

  system.primaryUser = user;
  users.users.${user}.home = "/Users/${user}";
  home-manager.users.${user} = ./home.nix;

  # Nix from the upstream installer (setup.sh), so nix-darwin manages it.
  nix.settings.trusted-users = [ user ];

  # SSH from my other machines: with the shared key (packages/creds), over Tailscale only.
  services.openssh = {
    enable = true;
    extraConfig = ''
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      AllowUsers ${user}@100.64.0.0/10 ${user}@fd7a:115c:a1e0::/48
    '';
  };

  # Touch ID for sudo, also inside Rex and tmux-like multiplexers.
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
  };

  system.stateVersion = 6;
}
