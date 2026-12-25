#!/usr/bin/env bash
# Changes your password on the Mac or on Linux: login, unlock and sudo. Any
# length works. You type every password and nothing is shown, kept or passed on a
# command line.
set -uo pipefail
[[ $EUID -ne 0 ]] || { echo "Run this as yourself, not with sudo."; exit 1; }

echo "This changes the password for $(id -un) on $(hostname -s): login, unlock and sudo."
read -r -p "Continue? [y/N] " answer
[[ $answer == [yY] ]] || exit 0

echo "Your current password first, if it asks."
sudo -v || exit 1

# passwd holds a normal user to a minimum length, but not root.
linux() {
  sudo passwd "$(id -un)" || { echo "Password not changed."; exit 1; }
  echo "Done. If the keyring asks at your next login, give it the old password once."
  echo "A disk passphrase is separate and stays as it was."
}

# macOS's minimum length is lifted for the change and put back afterwards.
macos() {
  rules=$(mktemp)
  sudo pwpolicy -getaccountpolicies 2>/dev/null | sed -n '/<?xml/,$p' >"$rules"
  trap restore_rules EXIT
  sudo pwpolicy -clearaccountpolicies >/dev/null || exit 1

  passwd || { echo "Password not changed."; exit 1; }

  # Saved passwords live in the login keychain, which has its own copy.
  echo "Now the same for your keychain: old password, then the new one twice."
  security set-keychain-password "$HOME/Library/Keychains/login.keychain-db" ||
    echo "Keychain not changed: macOS will ask for the old password at your next login."
}

restore_rules() {
  if [[ -s $rules ]]; then
    if sudo pwpolicy -setaccountpolicies "$rules" >/dev/null; then
      echo "macOS's password rules are back."
    else
      echo "Could not put the password rules back. They are saved in $rules"
      return
    fi
  fi
  rm -f "$rules"
}

case $(uname -s) in
  Darwin) macos ;;
  Linux) linux ;;
  *) echo "Only for macOS and Linux."; exit 1 ;;
esac
