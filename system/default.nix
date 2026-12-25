# Every NixOS module the desktops share. What is true of one machine only,
# its hardware included, is in hosts/<name>.
{
  imports = [
    ./options.nix

    ./nix/settings.nix
    ./nix/nix-ld.nix

    ./boot/loader.nix
    ../packages/control-panel/easy-boot.nix

    ./core/locale.nix
    ./core/networking.nix
    ./core/users.nix
    ./core/secrets.nix

    ./desktop/x11.nix
    ./desktop/keyd.nix
    ./desktop/i3.nix
    ./desktop/audio.nix
    ./desktop/fonts.nix
    ./desktop/apps.nix

    ./hardware/bluetooth.nix
    ../packages/control-panel/nixos.nix
    ./hardware/keychron.nix

    ./services/openssh.nix
    ./services/tailscale.nix
    ./services/snapshots.nix
    ./services/docker.nix
    ./services/orbs.nix

    ./home.nix
  ];
}
