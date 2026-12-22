# Everyday apps: the Mac versions of windows/README.md section 4, plus Rex,
# Tailscale and UTM (the Linux VM, hosts/utm). Casks unless nixpkgs builds the
# app for macOS.
{ pkgs, inputs, ... }:
let
  # The `rex` command from the preview channel (flake.nix input `rex`). Rex.app,
  # which runs the server on macOS, is installed by hand from the preview DMG
  # (mac/README.md): Homebrew's rex-app cask is the stable channel.
  rexPkg = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
in
{
  environment.systemPackages = [
    rexPkg
  ]
  ++ (with pkgs; [
    git
    claude-code
    codex
    rsync
  ]);

  homebrew = {
    enable = true;
    # Leave anything installed by hand alone, and don't upgrade on every
    # switch: Live and plug-in managers update themselves, and a surprise Live
    # update in the middle of a session is the thing to avoid.
    onActivation = {
      autoUpdate = false;
      upgrade = false;
      cleanup = "none";
    };
    casks = [
      "tailscale-app" # standalone Tailscale; sign in, name the machine macmini
      "ghostty"
      "raycast" # the Vicinae of the Mac: Option+D (set in Raycast)
      "firefox"
      "google-chrome"
      "obsidian"
      "claude"
      "chatgpt"
      "zoom"
      "github" # GitHub Desktop
      "flameshot" # Ctrl+; (aerospace.nix)
      "utm" # the Linux VM with a desktop (hosts/utm, mac/README.md)
    ];
  };
}
