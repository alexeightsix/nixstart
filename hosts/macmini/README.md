# Mac mini

## Install

1. Make the account with the short name `studio`.
2. Run:

   ```sh
   xcode-select --install
   git clone https://github.com/alexeightsix/nixstart ~/nixstart
   bash ~/nixstart/hosts/macmini/setup.sh
   ```

3. Allow what macOS asks for: AeroSpace, Tinycast, Karabiner, Capso, TV On, Hex.
4. Sign in to Tailscale (name it `macmini`) and Google Drive (personal account).
5. In Finder, open Google Drive and press **Enable**.
6. Run `hosts/macmini/setup.sh` again. Your music is in `~/Audio`.
7. In System Settings → Internet Accounts, add Google and leave only **Calendars** on.
8. In System Settings → Menu Bar → **Menu Bar Controls**, turn off all but KeepingYouAwake.
9. Open Disbar, click **Allow…** for the two settings files, skip Protection Override, and choose **None** for **All Apps**. Turn on **Open at login**.
10. On the PS5: Settings → System → Remote Play → turn it on, then **Link Device**. Run `tv ps5-link` and type its code.

**Change your password:** `shared/password.sh`

**Apply changes:** `hosts/macmini/setup.sh`

**Upgrade apps:** change the `homebrew-cask` commit in `flake.nix`.

## Audio

`hosts/macmini/audio.sh` lists what's missing; `hosts/macmini/audio.sh --open` opens the downloads.

**Live → Settings:**

- **Audio:** CoreAudio, Scarlett Solo USB in and out, 44.1 kHz. Buffer 64 or 128 to record, 256 or more to mix.
- **Plug-Ins:** Audio Units and VST3 system folders on, then Rescan.

**Guitar and bass:** Input 2, INST on, 48V off.

| Plug-in | Install with |
| --- | --- |
| Steven Slate Drums 5, EZdrummer 3 | `hosts/macmini/drums.sh` ([SSD5 notes](ssd5/README.md)) |
| TONEX | IK Product Manager |
| HALion Sonic, Groove Agent SE, Iconica Sketch | Steinberg Download Assistant |
| Neural Amp Modeler, TONE3000, TDR Nova, Valhalla Supermassive, Youlean Loudness Meter, Splice | `hosts/macmini/setup.sh` |

## Copy from the old PC before wiping it

| What | Where |
| --- | --- |
| User Library | `Documents\Ableton\User Library` |
| SSD5 kits | `Desktop\SSD5\ssd5-settings.ssd5kit`, `moon-ssd5.ssd5kit`, `SSD5Library\DrumKitPresets\User.lib\test.ssd5kit`, `Desktop\moon-midi.mid` |
| a2 | `Desktop\Ableton`: push all branches and the uncommitted work in the daw-foundation, daw-guest-driver and daw-interface worktrees; copy `.lead` |
| Scripts | `fixvel.py`, `trimtakes.py` in `AppData\Local\Temp\claude\s\780451606835\scratchpad` |
| Tones | `Documents\IK Multimedia\TONEX`, `Documents\NAM`, `%APPDATA%\TONE3000\Presets` and `LocalModels` |
| Ideas and masters | `Desktop\Song Ideas`, `Sound Recordings`, `Downloads\level-check`, RipX rips, EZdrummer user presets |
| `root@server` | `/root/brief` with `secrets/`, `/var/lib/brief`, `/var/lib/signal-cli`, root's Claude login, `~/dev`, `~/test` |

- In sets that point at `C:\…\Documents\Codex\…`, run **File → Collect All and Save** first.
- Revoke the Claude token pasted into a session on December 16.
- Don't copy Codex's `auth.json` or the vault's credential notes.

## Keys

Option is the Win key on the Keychron.

| Keys | Does |
| --- | --- |
| Option+1…0 | Go to workspace 1…10 |
| Option+Shift+1…0 | Send the window there |
| Option+J / K / B / O, or arrows | Focus left / down / up / right |
| Option+Shift+J / K / B / O, or arrows | Move the window |
| Option+H / Option+Shift+V | Split horizontally / vertically |
| Option+Shift+E | Toggle the split direction |
| Option+F | Full screen |
| Option+G | Tabbed |
| Option+Shift+Space | Floating on/off |
| Option+R | Resize (arrows, then Enter) |
| Option+Q | Close the window or app |
| Command+F4 | Quit the app |
| Option+D, or Ctrl+D outside terminals | Tinycast |
| Option+Enter | Rex |
| Option+A | Workspace 4 |
| Option+E | Finder |
| Option+V | Clipboard history |
| Ctrl+; | Screenshot the screen |
| Option+; | Capso: area, window, scrolling, video |
| F10 | Screenshot an area |
| Option+T | TV on |
| End twice | Type the saved text (`saved-text set` saves it) |
| Option+Z | Dictate; again to type it |
| Option+L | Lock |
| Option+Shift+S | Suspend |
| Option+Shift+R | Restart |
| Option+Shift+C | Reload the config |

| Workspace | Apps |
| --- | --- |
| 1 | Live |
| 2 | TONEX |
| 3 | Chrome |
| 4 | Rex, Claude, ChatGPT |
| 5 | Calendar |
| 6 | Obsidian |
| 7 | Zoom, Slack, Discord, Telegram, Teams |
| 8 | PS Remote Play |
| 10 | System Settings, Audio MIDI Setup |
