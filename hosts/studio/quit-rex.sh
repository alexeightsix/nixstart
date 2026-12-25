#!/bin/bash
# Asks before closing Rex, which has no such setting for the app itself.
# Karabiner runs this for Cmd+Q, Alt+F4 and Win+Q in Rex.
aerospace=/run/current-system/sw/bin/aerospace

# One question at a time, however often the key is pressed.
lock=${TMPDIR:-/tmp}/quit-rex.lock
find "$lock" -maxdepth 0 -mmin +1 -exec rmdir {} \; 2>/dev/null
mkdir "$lock" 2>/dev/null || exit 0
trap 'rmdir "$lock"' EXIT

/usr/bin/osascript >/dev/null 2>&1 <<'A' || exit 0
tell me to activate
display dialog "Close Rex?" with title "Rex" buttons {"Cancel", "Close"} default button "Cancel" cancel button "Cancel" with icon caution giving up after 30
if gave up of result then error number -128
A

for id in $("$aerospace" list-windows --monitor all --app-bundle-id com.superlogical.rex --format '%{window-id}'); do
  "$aerospace" close --quit-if-last-window --window-id "$id"
done
