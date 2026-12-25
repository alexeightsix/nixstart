#!/bin/bash
# The audio software Nix can't install: no cask or fixed download exists, only
# installers behind a vendor account. Shows what is there, and opens the page
# for each missing one. Installs nothing itself. Safe to rerun.
#   hosts/macmini/audio.sh         list only
#   hosts/macmini/audio.sh --open  also open the pages of what is missing
#
# For the agent: driving the browser is your job, not the user's. Use Claude in
# Chrome (the session must be started with `claude --chrome`) to open each page,
# find the Mac version and download it, then carry on here. The user does only
# the sign-ins, passwords, codes, CAPTCHAs, licence terms and purchases. Tell them
# the file, site and size before a download they have not already approved.
set -uo pipefail
open_pages=${1:-}
missing=0
plug=/Library/Audio/Plug-Ins

# name | where it lands (any match counts) | page or app | note
check() {
  local name=$1 where=$2 get=$3 note=$4 pattern
  IFS=';' read -ra patterns <<<"$where"
  for pattern in "${patterns[@]}"; do
    if compgen -G "$pattern" >/dev/null; then printf '  ok       %s\n' "$name"; return; fi
  done
  missing=$((missing + 1))
  printf '  MISSING  %s\n           %s\n           %s\n' "$name" "$note" "$get"
  if [[ $open_pages == --open ]]; then open "$get"; fi
}

echo "From Nix (hosts/macmini/setup.sh):"
check "Ableton Live 12 Suite" "/Applications/Ableton Live 12*.app" "https://www.ableton.com/en/account/" "Run hosts/macmini/setup.sh, then authorize Live with the Ableton account."
check "Neural Amp Modeler" "$plug/VST3/NeuralAmpModeler.vst3" "https://github.com/sdatkinson/NeuralAmpModelerPlugin/releases" "Run hosts/macmini/setup.sh."
check "TONE3000" "$plug/VST3/TONE3000*.vst3;$plug/Components/TONE3000*.component" "https://www.tone3000.com" "Run hosts/macmini/setup.sh."
check "TDR Nova" "$plug/VST3/TDR Nova.vst3;$plug/Components/TDR Nova.component" "https://www.tokyodawn.net/tdr-nova/" "Run hosts/macmini/setup.sh."
check "Valhalla Supermassive" "$plug/VST3/ValhallaSupermassive.vst3;$plug/Components/ValhallaSupermassive.component" "https://valhalladsp.com/shop/reverb/valhalla-supermassive/" "Run hosts/macmini/setup.sh."
check "Youlean Loudness Meter" "$plug/VST3/Youlean*.vst3;$plug/Components/Youlean*.component" "https://youlean.co/youlean-loudness-meter/" "Run hosts/macmini/setup.sh."

echo "From a vendor app Nix installs (sign in and click Install there):"
check "TONEX" "$plug/VST3/TONEX*.vst3;$plug/Components/TONEX*.component" "/Applications/IK Product Manager.app" "IK Product Manager. Restore the MESA/Boogie Reference purchase too."
check "HALion Sonic" "$plug/VST3/*/HALion Sonic*.vst3;$plug/VST3/HALion Sonic*.vst3" "/Applications/Steinberg Download Assistant.app" "Steinberg Download Assistant. Also get Acoustic Grand Piano."

echo "From the vendor's site:"
check "Steven Slate Drums 5" "$plug/VST3/SSD*.vst3;$plug/Components/SSD*.component" "https://my.stevenslateaudio.com" "Run hosts/macmini/drums.sh. 28 uses in your sets."
check "EZdrummer 3" "$plug/VST3/EZdrummer*.vst3;$plug/VST3/*/EZdrummer*.vst3;$plug/Components/EZdrummer*.component" "https://www.toontrack.com/product-manager/" "Run hosts/macmini/drums.sh. About 30 GB with the Core Library."

echo
echo "Devices plugged in:"
usb=$(ioreg -p IOUSB -l -w0 | grep '"USB Product Name"')
device() { if grep -q "$2" <<<"$usb"; then echo "  ok       $1"; else echo "  not seen $1"; fi; }
device "Blue Yeti" "USB Advanced Audio Device\|Yeti"
device "Akai MPK mini 3" "MPK mini"
device "Focusrite Scarlett Solo (no driver needed on a Mac)" "Scarlett"
device "Logitech G502" "G502"

echo
if ((missing)); then
  echo "$missing missing."
  echo "Agent: drive the browser for these (claude --chrome). The user only signs in."
else
  echo "Everything is installed."
fi
