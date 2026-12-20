# The workstation — MSI PRO B650M-A WIFI (MS-7D77).
#
#   Ryzen 9 7900X, 12C/24T                   Radeon RX 580 (Ellesmere/Polaris)
#   30GB DDR5, Kingston Fury Renegade        Realtek RTL8125 2.5GbE
#   Keychron keyboard                        MediaTek MT7922 Wi-Fi 6E + BT
#
# The counterpart to xps13.nix, and mutually exclusive with it: that one sets
# kvm-intel and forces Xe2 probing, this one sets kvm-amd and loads amdgpu.
# Neither is in system/default.nix for exactly that reason — the machine file
# imports the one that is true.
{
  pkgs,
  lib,
  ...
}:
{
  # Polaris is a decade-old architecture fully supported by the stable kernel,
  # so unlike the laptop there is no reason to track latest. The LTS kernel is
  # the better default on a machine that runs long builds.
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages;

  hardware.cpu.amd.updateMicrocode = true;

  # The MT7922 has no in-tree firmware; without this the adapter does not
  # appear at all. amdgpu wants its microcode from here too.
  hardware.enableRedistributableFirmware = true;

  boot.kernelModules = [ "kvm-amd" ];

  # Early KMS. Loading amdgpu from the initrd avoids the mode change partway
  # through boot, which on this card means a blank screen for a second or two.
  boot.initrd.kernelModules = [ "amdgpu" ];

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      libva-vdpau-driver # VA-API on top of VDPAU — Polaris has no native VA-API encode
      libvdpau-va-gl
    ];
  };

  # Five ALSA cards here against the laptop's one: the Focusrite Scarlett
  # Solo, the GPU's HDMI audio, the motherboard codec, a C-Media USB device
  # and an AKAI MPK mini 3. Without a rule the default is whatever pipewire
  # scores highest that boot, and it moves when a USB device is replugged.
  #
  # The Scarlett is the interface everything is plugged into, so it wins both
  # directions. Matched on a name prefix rather than the full node name,
  # because the full one embeds the unit's serial (Y7GY1AB6448934) and a
  # replacement Solo would not match. Card indices are no good either — they
  # renumber on replug.
  #
  # priority.session is what the default-node picker scores. Note that
  # `wpctl set-default` writes state under ~/.local/state/wireplumber that
  # wins over this; delete default-nodes there if a hand-set default sticks.
  services.pipewire.wireplumber.extraConfig."51-focusrite-default" = {
    "monitor.alsa.rules" = [
      {
        matches = [ { "node.name" = "~alsa_output\\.usb-Focusrite_Scarlett_Solo.*"; } ];
        actions.update-props = {
          "priority.session" = 2000;
          "priority.driver" = 2000;
        };
      }
      {
        # Mic1 is the XLR input; Mic2 is the instrument jack. Only one can be
        # the default, and the microphone is the one that belongs there.
        matches = [ { "node.name" = "~alsa_input\\.usb-Focusrite_Scarlett_Solo.*Mic1.*"; } ];
        actions.update-props = {
          "priority.session" = 2000;
          "priority.driver" = 2000;
        };
      }
    ];
  };
}
