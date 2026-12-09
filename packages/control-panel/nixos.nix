# System side of the control panel: bluetooth across sleep.
{ pkgs, ... }:
{
  # Sleeping with the headphones connected meant waking to them reattaching
  # while the Intel chip was still reloading its firmware: the audio transport
  # failed and WirePlumber left their profile "off", so they were connected but
  # missing from every sound menu. Dropping the radio first means they only
  # reconnect once the chip is back. The marker keeps a radio turned off by the
  # laptop speakers switch off across a sleep instead of turning it back on.
  powerManagement.powerDownCommands = ''
    if ${pkgs.bluez}/bin/bluetoothctl show | grep -q 'Powered: yes'; then
      touch /run/bluetooth-was-on
      ${pkgs.bluez}/bin/bluetoothctl power off || true
    fi
  '';
  # The adapter re-registers a moment after resume, so retry until it takes.
  powerManagement.resumeCommands = ''
    if [ -e /run/bluetooth-was-on ]; then
      rm -f /run/bluetooth-was-on
      for _ in $(seq 15); do
        ${pkgs.bluez}/bin/bluetoothctl power on >/dev/null 2>&1 && break
        sleep 1
      done
    fi
  '';
}
