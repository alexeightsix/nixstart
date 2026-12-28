# Mac mini

## Install

1. Make the account with the short name `studio`.
2. Run:

   ```sh
   xcode-select --install
   git clone https://github.com/alexeightsix/nixstart ~/dev/nixstart
   bash ~/dev/nixstart/hosts/studio/setup.sh
   ```

3. Allow what macOS asks for: AeroSpace, Tinycast, Karabiner, Capso, TV On, Hex.
4. Sign in to Tailscale (name it `studio`) and Google Drive (personal account).
5. In Finder, open Google Drive and press **Enable**.
6. Run `hosts/studio/setup.sh` again. Your music is in `~/Audio`.
7. In System Settings → Internet Accounts, add Google and leave only **Calendars** on. Open Itsycal and allow it to see your calendars.
8. In System Settings → Menu Bar → **Menu Bar Controls**, turn off all but Itsycal and KeepingYouAwake, and leave **burn-bar** on if it is listed (usage limits of Claude, Codex and Neon).
9. Open Disbar, click **Allow…** for the two settings files, skip Protection Override, and choose **None** for **All Apps**. Turn on **Open at login**.
10. On the PS5: Settings → System → Remote Play → turn it on, then **Link Device**. Run `tv ps5-link` and type its code.

**Change your password:** `shared/password.sh`

**Apply changes:** `hosts/studio/setup.sh`

**Upgrade apps:** change the `homebrew-cask` commit in `flake.nix`.

## Audio

`hosts/studio/audio.sh` lists what's missing; `hosts/studio/audio.sh --open` opens the downloads.

**Live → Settings:**

- **Audio:** CoreAudio, Scarlett Solo USB in and out, 44.1 kHz. Buffer 64 or 128 to record, 256 or more to mix.
- **Plug-Ins:** Audio Units and VST3 system folders on, then Rescan.

**Guitar and bass:** Input 2, INST on, 48V off.

**Volume slider and keys:** open **Proxy Audio Device Settings**, pick Scarlett Solo USB as its output, then choose **Proxy Audio Device** as the Mac's output (menu bar or `SwitchAudioSource -s "Proxy Audio Device"`). Live stays on the Scarlett. If it crackles, make its buffer larger. To go back: `SwitchAudioSource -s "Scarlett Solo USB"`.

**Volume knob:** the far right knob on the MPK mini.

| Plug-in | Install with |
| --- | --- |
| Steven Slate Drums 5, EZdrummer 3 | `hosts/studio/drums.sh` ([SSD5 notes](ssd5/README.md)) |
| TONEX | IK Product Manager |
| HALion Sonic, Groove Agent SE, Iconica Sketch | Steinberg Download Assistant |
| Neural Amp Modeler, TONE3000, TDR Nova, Valhalla Supermassive, Youlean Loudness Meter, Splice | `hosts/studio/setup.sh` |

## Keys

Switch the Keychron to **Mac**. Its layout is `shared/keyboard/keycron.layout`; load it with [VIA](https://usevia.app).

| Left key | Sends |
| --- | --- |
| Ctrl | Command |
| Win | Option |
| Alt | Control |

In Rex they are as on Windows: Ctrl is Ctrl, Alt is Command, and Ctrl+Shift+C / V copy and paste.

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
| Option+D | Tinycast |
| Option+Enter | Rex |
| Option+A | Workspace 4 |
| Option+E | Finder |
| Option+V | Clipboard history |
| Ctrl+; | Screenshot the screen |
| Option+; | Capso: area, window, scrolling, video |
| Fn+F10 | Screenshot an area |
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
| 3 | Chrome |
| 4 | Rex, Claude, ChatGPT |
| 5 | ForkLift |
| 6 | Obsidian |
| 7 | Zoom, Slack, Discord, Telegram, Teams |
| 8 | PS Remote Play |
| 10 | System Settings, Audio MIDI Setup |
