# Mac mini runbook

The Mac mini (`macmini`, Apple Silicon) is the music machine (Ableton Live, moved
over from the Windows desktop) and a daily driver. It is managed by nixstart like
the other machines: [`hosts/macmini`](../hosts/macmini) is a nix-darwin +
home-manager config, with GUI apps from Homebrew casks. A Linux desktop runs in a
UTM VM on it as the `utm` machine ([`system/machine-utm.nix`](../system/machine-utm.nix)).

Written December 22, 2026, **before the Mac arrived**: none of this has been run on
the Mac yet. Both configs evaluate (`nix eval` of `darwinConfigurations.macmini` and
`nixosConfigurations.utm` on the VM), but they have not been built or tested. Mark
steps as done or changed when you run them.

## Index

0. [Before leaving Windows](#0-before-leaving-windows)
1. [macOS, Nix and nixstart](#1-macos-nix-and-nixstart)
2. [Audio: Scarlett, Live and plug-ins](#2-audio-scarlett-live-and-plug-ins)
3. [Copying the music over](#3-copying-the-music-over)
4. [Workspaces (AeroSpace, the Mac's i3)](#4-workspaces-aerospace-the-macs-i3)
5. [Rex and Tailscale](#5-rex-and-tailscale)
6. [Linux VM (UTM)](#6-linux-vm-utm)
7. [What the config does](#7-what-the-config-does)
8. [Open items](#8-open-items)

## 0. Before leaving Windows

From an audit of every Claude Code, Claude app and Codex session on the PC and the
VM, and a sweep of the PC's drives, on December 22, 2026. These are the things the
Windows runbook and music notes missed or got wrong. Do them on Windows first.

**Projects**
- **Save and quit Live** first (it had `demo1 takes split.als` open during the sweep).
- The projects to keep are in **`Desktop\dev`** (2.5 GB, gathered December 20 for a Google
  Drive upload that was never confirmed). Some exist **only** there:
  - `demo1\demo1 Project` (1.42 GB, December 17–20, 46 guitar takes): the newest and biggest
  - `LiveGuitar\LiveGuitar Project\beat3.als`: the original beat3, the set that crashes
  - `FreeBass`, `moon fill trimmed2withbeats.als`, `Clips`, `Live Recordings`
- `beat3 Dry` (the Moon sets) is in both `Documents\Codex\2026-11-12\if-i\outputs` and
  `Desktop\dev`. LiveGuitar is in both `Desktop\Sessions` and `Desktop\dev`. Copy one of each.
- Every set keeps its audio inside its own project folder, so copy **whole project folders**.
  Some sets still point at `C:\…\Documents\Codex\…` paths: open each one and run
  **File → Collect All and Save** before copying.
- `vicentino-love-you` is someone else's Live 11 test set from the a2 project, not your music.

**User content that isn't in the obvious places**
- **User Library:** copy from `Documents\Ableton\User Library`, **not** the repo's
  `windows/snapshot/audio/User Library`, which is missing seven items: both grooves, both
  Punk racks, two templates and `SSD5 Drumverter source.als`. That file is now the only copy
  of the Drumverter rack (16 sets used `Downloads\SSD5 (Drumverter).adg`, which is gone). Copy
  `Remote Scripts\RetryTake` from there too, with the `button.json` that holds the learned pad,
  and leave out `__pycache__`.
- **TONE3000 presets** ("My Marshall + DS-1", "Linkin Park - Hybrid Theory") are in
  `%APPDATA%\TONE3000\Presets`, with a downloaded capture in `LocalModels`, **not** in
  `Documents\NAM`. Copy both folders, plus `Documents\NAM` (11 `.nam` files and an IR).
- **TONEX:** `Documents\IK Multimedia\TONEX` (`Library2.db` holds your tones and favourites).
  macOS uses the same folder under `~/Documents`.
- **SSD5:** the sample library is at `Desktop\SSD5\SSD5Library` (1.9 GB; SSD5's settings point
  there). Your kits `Desktop\SSD5\ssd5-settings.ssd5kit`, `moon-ssd5.ssd5kit`,
  `SSD5Library\DrumKitPresets\User.lib\test.ssd5kit` and `Desktop\moon-midi.mid` are not
  backed up anywhere else. The library itself can be downloaded again.
- **MPK Pad Editor backups:** `%LOCALAPPDATA%\MpkPadEditor\backups` (4 files, the MPK's nine
  programs). Not in the repo.
- Also worth keeping: `Desktop\Song Ideas`, `Sound Recordings`, `Downloads\level-check` (test
  masters), the RipX rips (942 MB), Ozone and EZdrummer user presets.

**Code and notes that live only in scratch folders** (the Claude app deletes old ones by itself):
- **EQ Trainer** (it isn't lost, as the music notes say; its 140 tests pass, and it runs on
  the Mac unchanged with Node): `AppData\Local\Claude-Data\claude_pzs8sxrjxfjjc\scratch-workspaces\5f39f95d-38ba-4800-b08c-ebe64f657b3a\cc466206-a77b-4159-89d6-ae57d68ad30b\scratch-2026-12-15-21d671\eq-trainer`
- **DAW Sync** (it isn't deleted either): `…\scratch-2026-12-06-25ce0c` in the same folder
- **5 Against All recovery** (the MySpace search, December 19): `…\scratch-2026-12-19-b70ccd\5-against-all-recovery`
- `fixvel.py` and `trimtakes.py`, which made the Moon velocity and takes sets, in
  `AppData\Local\Temp\claude\s\780451606835\scratchpad`
- `Desktop\dev\audio-review-api-prompt.md`, a mix-review app spec (December 22)

**a2** (the Rust DAW in `Desktop\Ableton`): 151 of its 270 local branches aren't on any remote,
the main checkout is 6 commits ahead, and the daw-foundation, daw-guest-driver and
daw-interface worktrees have uncommitted changes. `Desktop\Ableton\.lead` (the project
board) is its own git repo with no remote. Push everything and copy `.lead` off the PC.
Building a2 on macOS was never a goal: its VST3 hosting loads Windows DLLs only.

**VM-only projects:** `~/dev/agent-widgets`, `~/dev/hockey` (Demucs commentary removal) and
`~/test/my-app` have no git remote; the VM is their only copy.

**Secrets:** a Claude OAuth token was pasted into a December 16 Claude Code session
(`.claude\projects\C--Users-alexl-windows-reinstall-runbook\`), and two more copies of
`claude-token.txt` sit in the December 16 scratch folder and a Temp scratchpad. The token is
also baked into the NixOS ISO on the Kingston stick. Revoke it, then delete those files.
The same transcript also has a disk-encryption passphrase. Don't copy the Codex app's
`auth.json` or the Obsidian vault's credential notes to the Mac in plain form.

**Don't bother copying:** `Downloads\Toontrack` (14.2 GB, still there although Product
Manager's Free Up Disk Space was meant to clear it), the 3.8 GB TONEX installer zip in
`Documents\IK Multimedia\IK Product Manager`, and the 34 Pro Tools-only (AAX) plug-ins.
Vendor content (about 30 GB) downloads again on the Mac.

## 1. macOS, Nix and nixstart

1. **Setup Assistant.** Make the account with the short name **`alex`** (`user` in
   `flake.nix`; change it there if you pick another). Sign in with the Apple ID. Name the
   computer `macmini` (nix-darwin sets it again anyway).
2. **Command-line tools:** `xcode-select --install` (git, for cloning).
3. **Homebrew** ([brew.sh](https://brew.sh)): nix-darwin's homebrew module drives it but
   doesn't install it.
   ```sh
   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
   ```
4. **Nix**, the upstream multi-user installer, so nix-darwin manages Nix itself. (With the
   Determinate installer, `nix.enable = false` would be needed in `hosts/macmini/default.nix`.)
   ```sh
   sh <(curl -L https://nixos.org/nix/install)
   ```
   Open a new terminal afterwards.
5. **nixstart:** `git clone https://github.com/alexeightsix/nixstart ~/nixstart`
6. **First switch**, which installs nix-darwin, the casks and the home-manager config:
   ```sh
   sudo nix --extra-experimental-features 'nix-command flakes' \
     run nix-darwin/master#darwin-rebuild -- switch --flake ~/nixstart#macmini
   ```
   Later: `sudo darwin-rebuild switch --flake ~/nixstart#macmini`. Homebrew isn't upgraded
   on a switch (so Live never updates in the middle of a session); run `brew upgrade` when
   you choose.
7. **Permissions** macOS asks for once: AeroSpace (Accessibility), Raycast (Accessibility),
   flameshot (Screen Recording), Live and the browsers (Microphone, for the Scarlett), Rex.
8. **Raycast:** set its hotkey to **Option+D** (Settings → General), the Vicinae key on Linux
   and Windows. Turn off Spotlight's Cmd+Space if you like.
9. **A PC keyboard (the Keychron K2):** System Settings → Keyboard → Keyboard Shortcuts →
   Modifier Keys → choose the Keychron, then set **Option → Command** and **Command → Option**,
   so its Win key is Option. The K2 has a Mac/Windows switch too: set it to Mac. It does
   Bluetooth, which frees a USB-C port.

## 2. Audio: Scarlett, Live and plug-ins

The Windows setup this replaces: [windows/README.md §2–3](../windows/README.md#2-focusrite-scarlett-solo-and-daws)
and [windows/docs/music](../windows/docs/music/README.md).

**Interface.** The **Scarlett Solo 3rd Gen** is class compliant on macOS: no driver, and
Focusrite Control doesn't support it, so the config installs nothing for it. Plug it in with
a USB-C to USB-C cable (the Solo's port is USB-C). In **Live → Settings → Audio**: Driver
Type **CoreAudio**, input and output **Scarlett Solo USB**, **44.1 kHz**, buffer **256**
(128 or lower when playing through amp sims). Guitar and bass go into **Input 2** (INST on,
48V off): enable mono inputs 1/2 and route Main to 1/2, as on Windows. The Solo's knob is
still the only volume control. Check with Settings → Audio → Test Tone.

**What Windows needed that the Mac doesn't:** ASIO, ASIO4ALL, FlexASIO and the FlexASIO GUI.
Core Audio does all of it. To use two devices at once (for example the Yeti in and the Solo
out), make an **Aggregate Device** in Audio MIDI Setup and turn on drift correction for the
one that isn't the clock. Separate USB clocks crackled on Windows too, so prefer one device.
**BlackHole** (installed) replaces VB-CABLE for routing an app's audio into Live.

**Live.** `ableton-live-suite` (12.4.17, same as Windows) is installed by the config.
Authorize it with the Ableton account (the Suite licence covers the Mac), or offline with an
`.auz` file from the account page. Then:
- **Settings → Library:** User Library at `~/Music/Ableton/User Library` (copy yours there,
  section 3). Install the packs you use again from the account.
- **Settings → Plug-Ins:** turn on **Use Audio Units** and **Use VST3 Plug-in System Folders**
  (`/Library/Audio/Plug-Ins/VST3`), then Rescan. VST2 is only needed for B.O.D. (below).
- **Settings → Link, Tempo & MIDI:** the MPK mini 3 (Track and Remote on, as on Windows) and
  the USB piano. For **RetryTake**, choose it as a Control Surface after copying it
  (section 3). Restart Live after editing it. The last version was never tested on a real take.
- Live on macOS uses **Cmd** where Windows uses Ctrl, including **Cmd+1…5** for the grid. The
  workspace keys are on Option for that reason (section 4).

**Plug-ins.** These are the ones your saved sets actually use (from parsing all 26 sets),
then the rest:

| Plug-in | On the Mac |
| --- | --- |
| Steven Slate Drums 5 (28 uses) | Steven Slate Audio Center for macOS (no Homebrew cask): [stevenslatedrums.com](https://stevenslatedrums.com). Download the library again or copy `SSD5Library`, then load your `.ssd5kit` files. |
| IK TONEX (24 uses) | **IK Product Manager** (installed). Sign in, install TONEX and the library; restore the MESA/Boogie Reference purchase, which needs the ToneNET account on the same IK login. Copy `Documents/IK Multimedia/TONEX` for your tones. |
| TSE B.O.D. (20 uses, **VST2**) | Every Moon and beat3 Dry set, FreeBass and a template use it, as VST2. Install the macOS build from [TSE](https://www.tseaudio.com/software/BOD) **including its VST2**, and turn on VST2 in Live (custom folder `/Library/Audio/Plug-Ins/VST`), or those sets open with B.O.D. missing. |
| TONE3000 (5 uses) | Version 0.0.14 on Windows (VST3, CLAP, standalone; its source isn't recorded). Get the macOS build from [tone3000.com](https://www.tone3000.com) and copy its presets (section 0). |
| iZotope Ozone 12 (3 uses, Bass Control) | **Native Access** (installed). The Windows copy was a trial that expired; buy it or replace it with the Punk Master Chain, as on Windows. |
| Toontrack EZdrummer 3 | Toontrack Product Manager for macOS (no cask): [toontrack.com/product-manager](https://www.toontrack.com/product-manager/), the **Mac** button. Same account, same steps as Windows. No saved set uses it yet. |
| Neural Amp Modeler | macOS release from [GitHub](https://github.com/sdatkinson/NeuralAmpModelerPlugin/releases) (AU/VST3). Copy `Documents/NAM`. |
| Celemony Melodyne 5 | macOS installer from Celemony with the same licence. |
| Steinberg HALion Sonic | **Steinberg Download Assistant** and **Activation Manager** (installed). Download the sounds again. |
| Splice | Installed. Sign in. |
| Audio Assault Amp Locker | beat3 still references it. Get the macOS build from Audio Assault (the only local copy is a Windows installer). The original ask was BassTR. |
| Drumagog 6, zplane PEEL STEMS 2, Ample Bass P | Trials and demos that ended on Windows. Not needed unless an old set asks. |
| Separatit | Unfinished on Windows. On the Mac, route the source through BlackHole; Live's own Stem Separation works on recorded clips. |
| Punk Drum Chain, Punk Master Chain | Live racks in the User Library: they come over with it. |

**Windows-only tools and what replaces them:**
- **MPK Pad Editor** (PowerShell + WinMM): Akai's own **MPK mini 3 Program Editor** for macOS
  writes the same programs. Keep the Windows backups (section 0).
- **Ableton Last Set launcher**: Live → File → Open Recent Set.
- **AutoHotkey desktops and the TV script**: AeroSpace (section 4). The TV toggle (Win+T)
  isn't ported.
- On Windows, Live also starts at sign-in through a Startup shortcut (added December 21). On
  the Mac, add it under System Settings → General → Login Items if you want the same.

## 3. Copying the music over

About **3 GB** of essentials, or about **5 GB** with the SSD5 library and the RipX rips (from
the drive sweep). Over Tailscale, once both machines are on it (section 5):

1. On the Mac: System Settings → General → Sharing → **Remote Login** on.
2. On Windows, in Git Bash, for each folder (examples):
   ```sh
   scp -r "Desktop/dev/demo1" alex@macmini:Music/Projects/
   scp -r "Documents/Ableton/User Library" "alex@macmini:Music/Ableton/"
   scp -r "Documents/IK Multimedia/TONEX" "alex@macmini:Documents/IK Multimedia/"
   scp -r "Documents/NAM" alex@macmini:Documents/
   ```
3. TONE3000's presets go to the matching folder of the macOS app (check where it keeps them
   after installing).
4. Open each set on the Mac, check that the audio, plug-ins and presets load, then save.
   Keep the Windows copies until every set has been opened and saved on the Mac.

## 4. Workspaces (AeroSpace, the Mac's i3)

[AeroSpace](https://github.com/nikitabobko/AeroSpace) is an i3-style tiling window manager
for macOS: workspaces on number keys, a tree of splits, a text config, and it doesn't need
SIP turned off. The config is [`hosts/macmini/aerospace.nix`](../hosts/macmini/aerospace.nix);
it carries over `home/desktop/wm/i3.nix` (Linux) and `NativeDesktops.ahk` (Windows).

**The modifier is Option.** Live uses Cmd+1…5 and Cmd+letters, so a Cmd layer would take keys
away from it. On an Apple keyboard Option sits where Win sits on a PC keyboard; on the
Keychron, swap the modifiers (section 1) so Win is Option.

| Keys | Does | i3 / Windows |
| --- | --- | --- |
| Option+1…9, 0 | Workspace 1…10 | $mod+N / Win+N |
| Option+Shift+1…0 | Send the window to workspace N | $mod+Shift+N |
| Option+A | Workspace 4 (Claude) | Win+A |
| Option+Enter | New Ghostty window | $mod+Return |
| Option+Q | Close the window | $mod+q / Win+Q |
| Option+J / K / B / O, or arrows | Focus left / down / up / right | same |
| Option+Shift+J / K / B / O, or arrows | Move the window | same |
| Option+H / V | Split horizontally / vertically | $mod+h / v |
| Option+F | Full screen | $mod+f |
| Option+G | Accordion (i3's tabbed) | $mod+g |
| Option+E | Toggle the split direction | $mod+e |
| Option+Shift+Space | Floating on/off | same |
| Option+R | Resize mode (arrows, Enter/Esc to leave) | $mod+r |
| Option+Shift+C | Reload the config | same |
| Option+Shift+S | Sleep | $mod+Shift+s |
| Option+D | Raycast (set in Raycast) | $mod+d Vicinae |
| Ctrl+; | flameshot | same |

**Where apps go:** Live → 1, Rex and TONEX → 2, Firefox and Chrome → 3, Claude and ChatGPT → 4,
Obsidian → 6, Zoom, Slack, Telegram and Teams → 7, System Settings and Audio MIDI Setup → 10.
Rex, Firefox and Obsidian open at login. Only Live's main window tiles; its plug-in,
preferences and export windows float, so a plug-in never squeezes the arrangement.

**macOS settings for it** (in `macos.nix`): Spaces span all displays, Mission Control groups
windows by app, Spaces aren't reordered, and the Dock hides itself. If two screens are
attached, each AeroSpace workspace lives on one screen; i3's paired workspaces don't carry over.

## 5. Rex and Tailscale

**Tailscale:** `tailscale-app` is installed. Sign in to the same tailnet and name the
machine **`macmini`**. Then `ssh vm`, `ssh laptop` and the `B:`-style share work from the Mac.
The share only allows the Hyper-V NAT for now: to reach it from the Mac over Tailscale, add
`100.64.0.0/10` to `hosts allow` in `hosts/vm/samba.nix`, then connect in Finder with
**Go → Connect to Server → `smb://vm/backup`** as user `vm`.

**Rex, preview channel:**
- The **`rex` command** comes from the flake's `rex` input, which tracks the preview channel
  (1.1.0-preview.2 on December 22, 2026). home-manager adds its config; `services.rex` stays
  off because on macOS the app runs the server.
- **Rex.app** is installed by hand from the **preview** DMG: Homebrew's `rex-app` cask is the
  stable channel (1.0.1), whose server is too old for the custom Lua block types that
  `~/dev/agent-widgets` needs. On December 22, 2026 the preview app was 1.0.2 (build 2512),
  and its bundled server was 1.1.0-preview.2.
  ```
  https://blob.superlogical.com/download/rex-app/preview/latest.dmg
  ```
  Drag Rex to Applications. It updates itself on its own channel.
- Add the other machines as hosts, as on the laptop: `rex hosts add vm ssh://vm@vm`.

## 6. Linux VM (UTM)

A full Linux desktop (i3, the bar, Vicinae, Ghostty, zsh: the laptop's own modules) in a VM,
as the machine **`utm`** (aarch64-linux). Apple Silicon runs ARM Linux at native speed; x86
Linux would be emulated and slow. A few x86-only apps are left out on it: Slack, Discord,
Zoom, VIA, Hex, the Windows Rex client under Wine, and the agent CLIs (`agents = false`).

**UTM** (`utm` cask) is free and uses QEMU with Apple's hypervisor. (VMware Fusion and
Parallels also work; UTM is the free one that Nix can install.)

1. Download the **NixOS minimal ISO for aarch64** (`nixos-minimal-…-aarch64-linux.iso`) from
   [nixos.org/download](https://nixos.org/download) and check its `.sha256`.
2. **UTM → Create a New Virtual Machine → Virtualize → Linux.** Choose the ISO. Give it
   **8 GB** RAM, **4** cores and a **64 GB** disk. Under Display, pick
   **virtio-ramfb-gl** (GPU acceleration). Under Sharing, turn on clipboard sharing.
   Network: Shared.
3. Boot the ISO. In the console:
   ```sh
   sudo -i
   parted /dev/vda -- mklabel gpt
   parted /dev/vda -- mkpart ESP fat32 1MiB 1GiB
   parted /dev/vda -- set 1 esp on
   parted /dev/vda -- mkpart nixos ext4 1GiB 100%
   mkfs.fat -F 32 -n BOOT /dev/vda1
   mkfs.ext4 -L nixos /dev/vda2
   mount /dev/disk/by-label/nixos /mnt
   mkdir -p /mnt/boot && mount /dev/disk/by-label/BOOT /mnt/boot
   nix-shell -p git --run 'git clone https://github.com/alexeightsix/nixstart /mnt/etc/nixstart'
   nixos-install --flake /mnt/etc/nixstart#utm
   ```
   The labels `BOOT` and `nixos` are what `system/hardware/hw-utm.nix` mounts.
4. Shut down, remove the ISO from the VM's CD drive in UTM, and start it. Log in as `alex`
   with **`changeme`** and change it with `passwd`.
5. `sudo tailscale up --ssh` and approve the link, so it's `utm` on the tailnet. Clone nixstart
   into `~/nixstart` and apply later changes from inside with
   `sudo nixos-rebuild switch --flake ~/nixstart#utm`.
6. **Keys inside the VM:** i3's `$mod` is Super, which the VM gets from **Cmd**: the Cmd key on
   an Apple keyboard, or the **Alt** key on the Keychron once its modifiers are swapped
   (section 1). AeroSpace's Option bindings still work while the UTM window is focused, so
   Option+N switches Mac workspaces and Cmd+N switches i3 workspaces inside the VM. Give UTM a
   workspace of its own (Option+Shift+5 on its window, for example).

## 7. What the config does

| File | What's in it |
| --- | --- |
| [`hosts/macmini/default.nix`](../hosts/macmini/default.nix) | Host name, the `alex` user, Nix settings (flakes, weekly GC older than 30 days, store optimise), Touch ID for sudo, home-manager |
| [`hosts/macmini/audio.nix`](../hosts/macmini/audio.nix) | Casks: Ableton Live Suite, IK Product Manager, Native Access, Splice, Steinberg Download Assistant and Activation Manager, BlackHole |
| [`hosts/macmini/apps.nix`](../hosts/macmini/apps.nix) | Rex (preview), git, Claude Code, Codex, rsync; casks: Tailscale, Ghostty, Raycast, Firefox, Chrome, Obsidian, Claude, ChatGPT, Zoom, GitHub Desktop, flameshot, UTM. Homebrew never auto-updates or removes anything |
| [`hosts/macmini/aerospace.nix`](../hosts/macmini/aerospace.nix) | AeroSpace keys and window rules (section 4) |
| [`hosts/macmini/macos.nix`](../hosts/macmini/macos.nix) | Dock, Spaces, Finder, keyboard repeat, Caps Lock → Escape, dark mode, never sleep (the display sleeps after 15 min), restart after a power cut |
| [`hosts/macmini/zsh.nix`](../hosts/macmini/zsh.nix) | The shared zsh (`shared/zsh/rc.zsh`) and `shared/tools.json`, as on the VM |
| [`hosts/macmini/home.nix`](../hosts/macmini/home.nix) | Rex's config, git and Neovim from `shared/` |
| [`system/machine-utm.nix`](../system/machine-utm.nix), [`hw-utm.nix`](../system/hardware/hw-utm.nix) | The UTM guest: same `system/` and `home/` modules, virtio and SPICE |

Homebrew had no cask for these on December 22, 2026, so they stay manual: Toontrack Product
Manager, Steven Slate Audio Center, Neural Amp Modeler, Melodyne, TSE B.O.D., TONE3000, and
the Rex preview app.

## 8. Open items

- Nothing has been built yet. The first `darwin-rebuild switch` will show what needs fixing.
- **Bundle IDs** in the AeroSpace rules are from memory for Rex, TONEX and flameshot (they
  match by name or a guess). Check with `aerospace list-apps` and fix any that don't match.
- **USB-C ports.** A Mac mini plan on the VM (December 22) put the Scarlett straight into the
  Mac and the keyboard and mouse on a hub. It didn't count the TONEX pedal, the second display
  or the Bluetooth headphones (Blue Matrix). The Keychron can go Bluetooth.
- **Live's VST2 to VST3 swap:** check whether Live 12 offers to replace B.O.D. VST2 with a VST3
  build in the old sets. If it doesn't, keep the VST2.
- **A daily Nix cleanup on the VM** was asked for on December 21 and never added; its disk was
  90% full. The Mac has GC from the start.
