# macmini: Apple Silicon Mac mini, the music machine (Ableton Live) and a daily
# driver, managed with nix-darwin + home-manager. Bought December 2026.
#
# First switch (after the Nix installer, see mac/README.md):
#   sudo nix --extra-experimental-features 'nix-command flakes' \
#     run nix-darwin/master#darwin-rebuild -- switch --flake ~/nixstart#macmini
# Later: sudo darwin-rebuild switch --flake ~/nixstart#macmini
#
# GUI apps come from Homebrew casks through nix-darwin's homebrew module
# (audio.nix, apps.nix): vendors ship signed .app bundles and plug-in
# installers that nixpkgs doesn't carry. Command-line tools come from nixpkgs.
{
  lib,
  user,
  rev ? null,
  ...
}:
{
  imports = [
    ./audio.nix
    ./apps.nix
    ./aerospace.nix
    ./macos.nix
    ./zsh.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";
  nixpkgs.config.allowUnfreePredicate = import ../../lib/unfree.nix lib;

  # The nixstart commit applied, for `darwin-version --json`.
  system.configurationRevision = rev;

  networking = {
    hostName = "macmini";
    computerName = "macmini";
    localHostName = "macmini";
  };

  # The account made in Setup Assistant. Its short name must be `user` (flake.nix).
  system.primaryUser = user;
  users.users.${user}.home = "/Users/${user}";

  # Nix from the upstream installer (mac/README.md), so nix-darwin manages it.
  # With the Determinate installer this would have to be nix.enable = false.
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    trusted-users = [ user ];
  };
  nix.gc = {
    automatic = true;
    options = "--delete-older-than 30d";
  };
  nix.optimise.automatic = true;

  # Touch ID for sudo, also inside Rex and tmux-like multiplexers.
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
  };

  home-manager.users.${user} = import ./home.nix;

  system.stateVersion = 6;
}
