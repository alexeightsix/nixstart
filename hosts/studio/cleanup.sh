#!/bin/bash
# Removes what this Mac shouldn't have, which Nix can't do: Apple's preinstalled
# apps, casks dropped from the config (it never uninstalls: cleanup = "none"), and
# old downloads. hosts/studio/setup.sh runs it. Safe to rerun; asks for your password only
# when there is something to remove. Apple's apps come back from the App Store.
set -uo pipefail
[[ $EUID -ne 0 ]] || { echo "Run this as yourself, not with sudo."; exit 1; }
failed=0

# GarageBand with its instruments and loops (Live doesn't use them), iMovie, iWork.
apple=(
  "/Applications/GarageBand.app"
  "/Library/Application Support/GarageBand"
  "/Library/Application Support/Logic"
  "/Library/Audio/Apple Loops"
  "/Applications/iMovie.app"
  "/Applications/Keynote Creator Studio.app"
  "/Applications/Pages Creator Studio.app"
  "/Applications/Numbers Creator Studio.app"
)
for path in "${apple[@]}"; do
  [[ -e $path ]] || continue
  # Logic Pro shares these sounds: keep them if it is ever installed.
  if [[ $path == /Library/* ]] && compgen -G "/Applications/Logic Pro*.app" >/dev/null; then continue; fi
  if sudo rm -rf "$path"; then echo "Removed $path"; else echo "Could not remove $path"; failed=1; fi
done

brew=/opt/homebrew/bin/brew
if [[ -x $brew ]]; then
  drop() {
    [[ -d /opt/homebrew/Caskroom/$1 ]] || return 0
    "$brew" uninstall --cask "$1" || failed=1
  }
  drop blackhole-2ch
  drop capso
  defaults delete com.awesomemacapps.capso 2>/dev/null || true # its settings

  # Chrome comes from Nix now; this is the older second copy. Your profile stays.
  if [[ -d "/Applications/Nix Apps/Google Chrome.app" && -d /opt/homebrew/Caskroom/google-chrome ]]; then
    if pgrep -f "^/Applications/Google Chrome.app/" >/dev/null; then
      echo "Quit Chrome and run $0 again to remove its second copy."
    else
      drop google-chrome
    fi
  fi

  "$brew" cleanup --prune=all --quiet || true # installers, about 12 GB after a first setup
fi

[[ $failed -eq 0 ]] || echo "If macOS said \"Operation not permitted\", allow your terminal in System Settings > Privacy & Security > App Management, then run $0 again."
exit $failed
