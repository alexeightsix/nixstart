# Every NixOS module in this repository, for every machine.
#
# Machine-specific hardware modules are NOT here — system/hardware/xps13.nix
# and system/hardware/desktop.nix contradict each other (kvm-intel against
# kvm-amd, Xe2 force_probe against amdgpu) and are imported by the machine
# file that wants them: system/machine-laptop.nix, system/machine-studio-desktop.nix.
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

    ./home.nix
  ];
}
