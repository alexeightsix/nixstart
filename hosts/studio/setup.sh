#!/bin/bash
# Bootstraps the Mac: only what has to exist before Nix can take over, which is
# Apple's Command Line Tools and Nix itself (a pinned release). Everything else,
# Homebrew included, comes from the studio config at the versions flake.nix and
# flake.lock pin. Run it in a terminal; it asks for your password. Safe to rerun.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd -P) # path: below takes no link
[[ $EUID -ne 0 ]] || { echo "Run this as yourself, not with sudo."; exit 1; }

nix_version=2.36.1
nix_sha256=70747cfedea7aa9306e0aed7344736d95602c7c85578a2d4b5f23e9a3f1bcd36

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install 2>/dev/null || true
  echo "Click Install in the Command Line Tools window. Waiting for it to finish..."
  until xcode-select -p >/dev/null 2>&1; do sleep 10; done
fi

if [[ ! -x /nix/var/nix/profiles/default/bin/nix && ! -x /run/current-system/sw/bin/nix ]]; then
  installer=$(mktemp)
  curl -fsSL "https://releases.nixos.org/nix/nix-$nix_version/install" -o "$installer"
  echo "$nix_sha256  $installer" | shasum -a 256 -c -
  sh "$installer" --daemon
fi
export PATH="/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:$PATH"

# Build first, as you, so flake.lock stays yours and a mistake in the config
# shows up before anything changes. path: so files not yet in git count too.
[[ -O $repo/flake.lock ]] || sudo chown "$(id -un)" "$repo/flake.lock"
system=$(nix --extra-experimental-features 'nix-command flakes' \
  build "path:$repo#darwinConfigurations.studio.system" --no-link --print-out-paths)

# Chrome updates itself, and the switch below puts back the version Nix pins. Doing
# that under a running Chrome breaks it: no sound in videos, and it keeps launching
# helpers that macOS rejects, which stops other apps from starting too.
chrome="Applications/Google Chrome.app/Contents/Info.plist"
version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1" 2>/dev/null || true; }
chrome_now=$(version "/Applications/Nix Apps/${chrome#Applications/}")
if pgrep -x "Google Chrome" >/dev/null && [[ $chrome_now != "$(version "$system/$chrome")" ]]; then
  read -r -p "Chrome has to close while its version changes. Quit it now? [y/N] " answer
  [[ $answer == [yY] ]] || { echo "Nothing changed. Run this again when Chrome is closed."; exit 1; }
  osascript -e 'tell application id "com.google.Chrome" to quit' || true
  until ! pgrep -x "Google Chrome" >/dev/null; do sleep 1; done
  reopen_chrome=1
fi

# On the first switch, nix-darwin won't replace files in /etc that it doesn't
# recognise. Keep them as *.before-nix-darwin; put them back if it fails.
moved=()
restore() { for f in ${moved[@]+"${moved[@]}"}; do [[ -e $f ]] || sudo mv "$f.before-nix-darwin" "$f"; done; }
trap restore EXIT
if [[ ! -e /run/current-system ]]; then
  for f in /etc/bashrc /etc/zshrc /etc/zprofile /etc/nix/nix.conf; do
    if [[ -f $f && ! -L $f && ! -e $f.before-nix-darwin ]]; then
      sudo mv "$f" "$f.before-nix-darwin"
      moved+=("$f")
    fi
  done
fi

# Homebrew downloads in silence, and Ableton alone is 5.5 GB: every 15 seconds,
# say what is still coming and how far it has got.
progress() {
  local dir="$HOME/Library/Caches/Homebrew/downloads" f name size line last=
  while sleep 15; do
    line=
    for f in "$dir"/*.incomplete; do
      size=$(stat -f %z "$f" 2>/dev/null) || continue
      name=${f##*/}; name=${name#*--}
      line+="  ${name%.incomplete} $((size / 1000000)) MB"
    done
    [[ -z $line || $line == "$last" ]] || echo "Downloading:$line"
    last=$line
  done
}
progress &
progress_pid=$!
trap 'kill "$progress_pid" 2>/dev/null || true; restore' EXIT

# What darwin-rebuild switch does, with the system built above: running it here
# would evaluate again as root and download every input a second time.
sudo -H "$(command -v nix-env)" -p /nix/var/nix/profiles/system --set "$system"
sudo -H "$system/activate"
kill "$progress_pid" 2>/dev/null || true

[[ -z ${reopen_chrome:-} ]] || open -g "/Applications/Nix Apps/Google Chrome.app"

"$repo/hosts/studio/cleanup.sh" || true

# Hex keeps its settings in the app too. Option+Z is AeroSpace's (aerospace.nix), so
# Hex's own key is parked on one nobody presses: by default it would use Option.
hex=/opt/homebrew/bin/hex
if [[ -x $hex ]]; then
  { "$hex" start && "$hex" settings set shortcut_mode toggle &&
    "$hex" settings set dictation_hotkey option+shift+f12 &&
    "$hex" settings set labs.hide_menu_bar_icon true &&
    "$hex" settings set release_microphone_while_idle true && # or macOS always shows its orange mic
    "$hex" settings set capture.hotkey option+shift+f11; } >/dev/null || # it was Option+Shift+S, suspend
    echo "Open Hex, finish its first run, then run setup.sh again to set its key."
fi

# Rex keeps its theme and font in the app, out of Nix's reach.
if "$repo/hosts/studio/rex-settings.sh"; then
  echo "Done."
else
  echo "Done, except Rex's theme: quit and reopen Rex so it sees that Remote Control is on, then run"
  echo "  $repo/hosts/studio/rex-settings.sh"
fi
