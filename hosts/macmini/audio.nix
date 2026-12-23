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
#
# The Windows Ableton Last Set launcher has no Mac version here (Live can't
# reopen the last set by itself): use File > Open Recent Set.
{ ... }:
{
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
