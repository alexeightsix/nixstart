# The studio half of the Mac: Ableton Live and the vendor managers that
# install and authorize the plug-ins. What the managers install (the plug-ins
# themselves, libraries, licences) is per account and stays manual: see
# mac/README.md, "Audio". The Windows setup this ports is in
# windows/README.md sections 2 and 3 and windows/docs/music/.
#
# Not here because Homebrew has no cask for them (checked December 22, 2026):
# Toontrack Product Manager, Steven Slate Audio Center, Neural Amp Modeler,
# Celemony Melodyne, TSE B.O.D. The runbook links their macOS downloads.
#
# No Focusrite package: the Scarlett Solo 3rd Gen is class compliant on macOS
# and Focusrite Control doesn't support it, so it needs no driver.
{ pkgs, ... }:
let
  # Ableton Last Set, the Windows launcher (snapshot/desktop/AbletonLastSet)
  # for the Mac: opens the newest saved Live set. Live, already open, asks to
  # save the current set and then loads it. Raycast finds it as a script
  # command (home.nix) and it is on PATH as `ableton-last-set`.
  abletonLastSet = pkgs.writeShellApplication {
    name = "ableton-last-set";
    text = ''
      newest=$(find "$HOME/Music" "$HOME/Documents" "$HOME/Desktop" "$HOME/Downloads" \
          -name '*.als' -type f \
          -not -path '*/Backup/*' -not -path '*/User Library/*' \
          -not -path '*/Factory Packs/*' -not -path '*/Packs/*' \
          -print0 2>/dev/null \
        | xargs -0 stat -f '%m %N' 2>/dev/null \
        | sort -rn | head -n 1 | cut -d' ' -f2-)
      if [ -z "$newest" ]; then
        open -a "Ableton Live 12 Suite"
      else
        echo "Opening $newest"
        open -a "Ableton Live 12 Suite" "$newest"
      fi
    '';
  };
in
{
  environment.systemPackages = [ abletonLastSet ];

  homebrew.casks = [
    # Live 12 Suite, the licence bought for Windows (authorize in the app or
    # with an offline .auz from the Ableton account). 12.4.17, same as Windows.
    "ableton-live-suite"

    # TONEX (and the MESA/Boogie Reference collection), from IK's account.
    "ik-product-manager"
    # iZotope Ozone 12 (now sold through Native Instruments).
    "native-access"
    "splice"

    # HALion Sonic and its Acoustic Grand Piano, from the Cubase days.
    "steinberg-download-assistant"
    "steinberg-activation-manager"

    # A virtual audio device: the macOS VB-CABLE, for routing one app's output
    # into Live or a voice remover (Separatit needed VB-CABLE on Windows).
    "blackhole-2ch"
  ];
}
