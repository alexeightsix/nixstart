# Dell XPS 13 9350 (Lunar Lake).
#
#   Core Ultra 7 258V (Series 2), 8 cores      Intel Arc 140V graphics
#   32GB LPDDR5X-8533, soldered                Killer Wi-Fi 7 BE201 + BT 5.4
#   Platinum backlit keyboard, fingerprint     60W USB-C charger
#
# Shipped with Ubuntu 24.04, so it is a Dell-certified Linux machine and the
# awkward parts are firmware and kernel version rather than missing drivers.
{
  pkgs,
  ...
}:
{
  # Lunar Lake is new enough that the LTS kernel is the wrong default here:
  # Xe2 graphics, the BE201 wifi and the SOF audio topology all landed
  # across 6.11–6.13.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  hardware.cpu.intel.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;
  boot.kernelModules = [ "kvm-intel" ];

  # Arc 140V is driven by `xe`, not `i915`. Both are built in; the newer
  # kernels pick xe for Lunar Lake on their own, and this makes it explicit
  # rather than depending on that default holding.
  boot.kernelParams = [
    "i915.force_probe=!7d55"
    "xe.force_probe=7d55"
  ];

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      intel-media-driver # iHD — VA-API for Xe2
      vpl-gpu-rt # QSV encode/decode
      intel-compute-runtime
    ];
  };

  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  # Lunar Lake has no S3; suspend is s2idle (modern standby). Saying so
  # avoids the kernel picking a state the firmware does not implement.
  #
  # Hibernate (used by criticalPowerAction below and home/desktop/power/idle.nix)
  # resumes from the swap partition, found by its swsuspend signature.
  #
  # HibernateMode = shutdown: the default `platform` runs every driver's
  # .poweroff callback, btintel_pcie returns -EBUSY from it, and the kernel
  # treats that as a wakeup and rolls the hibernation back (about a third of
  # the time), wedging Bluetooth. `shutdown` skips those callbacks; the only
  # loss is RTC/wake-on-LAN wake.
  #
  # Caveat: swap is not encrypted, so a hibernate image (RAM, keys included)
  # lands on plain disk. Fixing that is a partition change.
  systemd.sleep.settings.Sleep = {
    SuspendState = "freeze";
    HibernateMode = "shutdown";
  };

  # Compressed swap in RAM, used before the swap partition (higher priority),
  # so memory pressure stays fast and less ends up on the unencrypted disk.
  # Hibernate still writes to the partition: systemd never hibernates to zram.
  zramSwap.enable = true;

  # Under sustained memory pressure, kill the one app causing it rather than
  # letting the whole machine stall. Apps each get their own app-*.scope (the
  # launcher and Ghostty start them that way), so that is what gets killed,
  # not the session.
  systemd.oomd.enableUserSlices = true;

  # Audio needs the SOF firmware on this platform; without it the speakers
  # and the internal mic simply do not appear.
  hardware.firmware = [ pkgs.sof-firmware ];

  # On 2026-12-21 the card came up on the "off" profile after a boot (no
  # speaker, no mic, only "Dummy Output"), likely because the SOF card was not
  # ready when WirePlumber chose. HiFi is the profile with the speaker and the
  # internal mic, so it is pinned.
  services.pipewire.wireplumber.extraConfig."51-xps-audio-profile" = {
    "monitor.alsa.rules" = [
      {
        matches = [ { "device.name" = "~alsa_card\\..*sof_sdw.*"; } ];
        actions.update-props."device.profile" = "HiFi";
      }
    ];
  };

  # The internal mics are digital, on the rt714's DMIC inputs. On 2026-12-21
  # its input selectors were left on the analog MIC1/MIC2 (UCM's boot setup did
  # not run), so the mic gave only silence; DMIC4 on all four is what worked.
  # Runs after WirePlumber so it lands after anything UCM sets.
  # shortcut: values found by trial on one boot; revisit if the mic goes quiet.
  systemd.user.services.xps-mic-inputs = {
    description = "Point the rt714 mic inputs at the built-in digital mics";
    wantedBy = [ "wireplumber.service" ];
    after = [ "wireplumber.service" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.alsa-utils ];
    script = ''
      # The card's controls appear a few seconds into the session.
      for _ in $(seq 30); do
        amixer -c 0 cget name='rt714 ADC 22 Mux' >/dev/null 2>&1 && break
        sleep 1
      done
      sleep 5
      for n in 22 23 24 25; do
        amixer -q -c 0 cset name="rt714 ADC $n Mux" DMIC4
      done
    '';
  };

  # The fingerprint reader in the "Platinum Backlit ... with Fingerprint
  # Reader" option. fprintd drives it for login and sudo; if enrolment
  # fails, this is the thing to turn off first — nothing else depends on it.
  services.fprintd.enable = true;

  # Battery. power-profiles-daemon rather than TLP: it is what the
  # Dell-certified Ubuntu image uses, it cooperates with upower, and the two
  # conflict if both are on.
  services.power-profiles-daemon.enable = true;
  services.upower = {
    enable = true;
    percentageLow = 20;
    percentageCritical = 10;
    percentageAction = 5;
    criticalPowerAction = "Hibernate";
  };

  services.thermald.enable = true;

  # BIOS and device firmware from Dell through LVFS: `fwupdmgr refresh`,
  # then `fwupdmgr update`. Lunar Lake fixes still arrive this way.
  services.fwupd.enable = true;

  # Lid, power button, and the keyboard backlight.
  services.logind.settings.Login = {
    HandleLidSwitch = "suspend";
    HandleLidSwitchExternalPower = "suspend";
    HandlePowerKey = "suspend";
  };

  environment.systemPackages = with pkgs; [
    brightnessctl
    powertop
    intel-gpu-tools
  ];

  networking.networkmanager.wifi.backend = "iwd";
}
