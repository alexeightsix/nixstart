#!/bin/bash
# Steven Slate Drums 5 and EZdrummer 3. Each vendor's installer app is behind an
# account login, so Nix can't fetch it. This opens the download page of what is
# missing, waits for the .dmg to land in Downloads, checks Apple's signature,
# installs the app and opens it. Then sign in there and click Install.
# Safe to rerun. Asks for your password if an installer needs it.
#
# For the agent: driving the browser is your job, not the user's. Use Claude in
# Chrome (the session must be started with `claude --chrome`) to open each page,
# find the Mac version and download it, then carry on here. The user does only
# the sign-ins, passwords, codes, CAPTCHAs, licence terms and purchases. Tell them
# the file, site and size before a download they have not already approved.
set -uo pipefail
shopt -s nullglob nocaseglob
plug=/Library/Audio/Plug-Ins
downloads=$HOME/Downloads
mount=
cleanup() { [[ -z $mount ]] || hdiutil detach "$mount" -quiet; mount=; }
trap cleanup EXIT

have() { compgen -G "$1" >/dev/null; }

find_dmg() { # newest finished download matching the pattern
  local f newest=
  for f in "$downloads"/$1; do
    [[ $f == */ik_* ]] && continue
    [[ -z $newest || $f -nt $newest ]] && newest=$f
  done
  printf '%s' "$newest"
}

install_dmg() {
  local dmg=$1 item signer answer
  mount=$(mktemp -d)
  hdiutil attach "$dmg" -nobrowse -readonly -quiet -mountpoint "$mount" || { mount=; echo "Could not open $dmg"; return 1; }
  # Toontrack ships one installer per macOS version, in folders; take the newest.
  local items=("$mount"/*.pkg "$mount"/*.app "$mount"/*"or higher"/*.pkg)
  item=${items[0]:-}
  [[ -n $item ]] || { echo "No installer inside $dmg"; cleanup; return 1; }
  if [[ $item == *.pkg ]]; then
    spctl -a -t install "$item" 2>/dev/null || { echo "macOS does not trust $item. Not installed."; cleanup; return 1; }
    signer=$(pkgutil --check-signature "$item" | grep -m1 '1\. ')
  else
    spctl -a -t exec "$item" 2>/dev/null || { echo "macOS does not trust $item. Not installed."; cleanup; return 1; }
    signer=$(codesign -dvv "$item" 2>&1 | grep -m1 '^Authority=')
  fi
  echo "Found ${item##*/}, signed by: ${signer#*=}"
  read -r -p "Install it? [y/N] " answer
  [[ $answer == [yY] ]] || { cleanup; return 1; }
  if [[ $item == *.pkg ]]; then
    sudo installer -pkg "$item" -target /
  else
    ditto "$item" "/Applications/${item##*/}"
  fi
  local result=$?
  cleanup
  return $result
}

# name | plug-in | installer app | .dmg name | page | what to do in the app
drum() {
  local name=$1 plugin=$2 app=$3 pattern=$4 page=$5 todo=$6 dmg apps
  echo
  if have "$plugin"; then echo "$name is installed."; return; fi
  if ! have "$app"; then
    dmg=$(find_dmg "$pattern")
    if [[ -z $dmg ]]; then
      echo "$name: sign in on the page that just opened and download the Mac version."
      echo "Waiting for it in Downloads (Ctrl+C to stop)..."
      open "$page"
      until dmg=$(find_dmg "$pattern"); [[ -n $dmg ]]; do sleep 3; done
      sleep 2
    fi
    install_dmg "$dmg" || return
  fi
  apps=()
  while IFS= read -r line; do apps+=("$line"); done < <(compgen -G "$app")
  [[ ${#apps[@]} -eq 0 ]] || open "${apps[0]}"
  echo "$name: $todo"
}

drum "Steven Slate Drums 5" "$plug/VST3/SSD*.vst3" "/Applications/*Slate*Audio*Center*.app" \
  "*slate*.dmg" "https://my.stevenslateaudio.com" \
  "sign in to Slate Audio Center, then install SSD5 (you had the free Deluxe 2 kit)."

drum "EZdrummer 3" "$plug/VST3/*EZdrummer*.vst3" "/Applications/Toontrack/*Product*Manager*.app" \
  "*product*manager*.dmg" "https://www.toontrack.com/product-manager/" \
  "sign in to Product Manager, then install and authorize EZdrummer 3 and its Core Library (about 30 GB)."
