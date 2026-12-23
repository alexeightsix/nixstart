# utm: the Linux desktop in a UTM VM on the Mac mini (Apple Silicon, so
# aarch64-linux). The same system/ and home/ modules as laptop and studio:
# i3, the bar, Vicinae, ghostty, zsh. Reached over Tailscale as `utm`.
#
# Install: mac/README.md, "Linux VM (UTM)". Apply from inside it:
#   sudo nixos-rebuild switch --flake ~/nixstart#utm
{ lib, ... }:
{
  imports = [ ./hardware/hw-utm.nix ];

  networking.hostName = "utm";

  nixstart.system = {
    user.initialPassword = "changeme";
  };

  home-manager.users.alex.nixstart.home = {
    desktop = {
      # One virtual screen whose size follows the UTM window.
      monitors = null;
      dpi = null;
    };

    languages = [
      "node"
      "python"
      "rust"
    ];
    databases = false;
    # The agent CLIs come from flakes with no aarch64-linux build (pi).
    agents = false;
  };
}
