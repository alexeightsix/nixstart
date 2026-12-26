#!/bin/bash
# Rex's app settings on the Mac, matched to Ghostty on Linux and to
# shared/dotfiles/rex/config.ini. Rex keeps these in the app, where Nix
# can't write them, so this sends them to the running app. Safe to run again.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"

open -g -a Rex
for _ in {1..20}; do "$rex" client ls 2>/dev/null | grep -q ' app ' && break; sleep 1; done

failed=0
# Rex 1.1's server, which the widgets need, is only in the snapshot builds so far.
"$rex" do client.update.set_channel channel=snapshot >/dev/null || failed=1
set_() { "$rex" do "client.setting.$1" "value=$2" >/dev/null || { echo "failed: $1 = $2"; failed=1; }; }

"$rex" do client.theme.import "path=$repo/shared/dotfiles/rex/rose-pine.ghostty" || failed=1
set_ interface.appearance.scheme dark
set_ interface.appearance.style glass # the transparency in home.nix needs it
set_ interface.toolbar.layout left
set_ interface.panes.density compact
set_ interface.panes.headers hidden
set_ interface.splits_focus.autobalance false
set_ terminal.typography.font "JetBrainsMono Nerd Font"
# 10 pt on Linux is about 13 on a Mac, which counts 72 points to the inch, not 96.
set_ terminal.typography.size 13
set_ terminal.advanced_fonts.ligatures false
set_ terminal.colors.contrast false
set_ terminal.cursor.style bar
set_ terminal.cursor.blink off
set_ terminal.cursor.shaders false
set_ terminal.selection.copy_on_select true
set_ terminal.shell.command "/bin/zsh --login"
# packages/agent-bell notifies of a program that waits, also with Rex in front.
"$rex" do client.setting.notifications.activity.status_blocked notifications=false >/dev/null || failed=1
exit $failed
