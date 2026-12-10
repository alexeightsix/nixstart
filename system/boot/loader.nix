{ ... }:
{
  boot.loader = {
    systemd-boot = {
      enable = true;

      # Three entries in the boot menu, not every generation ever built. The
      # ESP is 1 GiB and each entry drags a kernel and initrd into it, so an
      # unbounded menu is what eventually fills /boot and makes the next
      # switch fail mid-install.
      #
      # This bounds the menu only. The system profile keeps its generations
      # until nix.gc sweeps them at 30 days (see system/nix/settings.nix), which
      # is deliberate: a generation older than the third newest is still
      # rollback-able with `nixos-rebuild switch --rollback`, it just is not
      # offered at boot.
      configurationLimit = 3;

      # Otherwise `init=/bin/sh` at the boot menu is a root shell.
      editor = false;
    };
    efi.canTouchEfiVariables = true;
  };

  # No PC speaker beep.
  boot.blacklistedKernelModules = [
    "pcspkr"
    "snd_pcsp"
  ];
}
