# The studio half of the Mac: Ableton Live and the vendor managers that
# install and authorize the plug-ins. What the managers install (the plug-ins
# themselves, libraries, licences) is per account and stays manual: see
# hosts/macmini/README.md, "Audio".
#
# Not here because Homebrew has no cask for them (checked December 22, 2026):
# Toontrack Product Manager and Steven Slate Audio Center. hosts/macmini/audio.sh walks
# through those.
#
# No Focusrite package: the Scarlett Solo 3rd Gen is class compliant on macOS
# and Focusrite Control doesn't support it, so it needs no driver.
#
# The Scarlett gives macOS no volume control, so the menu bar slider and the
# volume keys do nothing on it. Proxy Audio Device (below) is a virtual output
# that has a volume and passes everything on to the Scarlett: make it the Mac's
# output and the slider and keys work. Live keeps the Scarlett itself, so it
# skips the proxy and its buffer. In use since December 24, 2026.
#
# Live can't reopen the last set by itself: use File > Open Recent Set.
{ config, pkgs, ... }:
let
  user = config.system.primaryUser;
  nam = pkgs.neural-amp-modeler;
in
{
  # Neural Amp Modeler, copied to where Live scans. Only ever its own bundles.
  system.activationScripts.postActivation.text = ''
    echo "installing Neural Amp Modeler..." >&2
    mkdir -p /Library/Audio/Plug-Ins/VST3 /Library/Audio/Plug-Ins/Components
    ${pkgs.rsync}/bin/rsync -a --delete --chmod=u+w ${nam}/VST3/NeuralAmpModeler.vst3 /Library/Audio/Plug-Ins/VST3/
    ${pkgs.rsync}/bin/rsync -a --delete --chmod=u+w ${nam}/AU/NeuralAmpModeler.component /Library/Audio/Plug-Ins/Components/
    ${pkgs.rsync}/bin/rsync -a --delete --chmod=u+w ${nam}/APP/NeuralAmpModeler.app /Applications/

    # The Blue Yeti (USB name "USB Advanced Audio Device") is the Mac's microphone
    # when it is plugged in. Live picks its own input, so this leaves the Scarlett be.
    launchctl asuser "$(id -u ${user})" sudo -u ${user} \
      ${pkgs.switchaudio-osx}/bin/SwitchAudioSource -t input -s "USB Advanced Audio Device" >/dev/null \
      || echo "Blue Yeti not found; left the microphone as it was" >&2
  '';

  # The MPK mini's far right knob (CC 77) is the Mac's volume.
  launchd.user.agents.midi-volume.serviceConfig = {
    ProgramArguments = [
      "${pkgs.midi-volume}/bin/midi-volume"
      "MPK mini"
      "77"
    ];
    RunAtLoad = true;
    KeepAlive = true;
  };

  homebrew.casks = [
    # Live 12 Suite, your licence (authorize in the app or
    # with an offline .auz from the Ableton account). 12.4.17.
    "ableton-live-suite"

    # Volume slider and keys for the Scarlett (see the top of this file). 1.1.0.1.
    # Installing or removing it restarts macOS's audio, which cuts the sound for a moment.
    "proxy-audio-device"

    # TONEX (and the MESA/Boogie Reference collection), from IK's account.
    "ik-product-manager"
    # Native Instruments, such as the free Kontakt Player.
    "native-access" # no checksum to pin: always the newest
    "splice"

    # HALion Sonic and its Acoustic Grand Piano, from the Cubase days.
    "steinberg-download-assistant"
    "steinberg-activation-manager"
    "steinberg-library-manager"
    "steinberg-mediabay"

    # The amp-capture plug-in on the guitar tracks: 0.0.14.
    "tone3000"

    # Mixing and mastering, all free: a dynamic EQ, a reverb and a loudness meter.
    "tdr-nova"
    "valhalla-supermassive"
    "youlean-loudness-meter"
  ];
}
