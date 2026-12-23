# Gear and setup

What the studio PC has and how it's wired, as recorded in past chats. Install steps live in the [main runbook](../../README.md#2-focusrite-scarlett-solo-and-daws). [Back to index](README.md)

## Hardware

- **Interface:** Focusrite **Scarlett Solo 3rd Gen**, driver **Focusrite USB ASIO**, 44.1 kHz, 256-sample buffer (128 or lower when playing through amp sims). Guitar/bass go into **Input 2** (Inst/Hi-Z, 48V off). Speakers on the rear outputs; headphones and rear outs share one signal and one analogue knob, which can't be MIDI-mapped.
- **Controller:** Akai **MPK mini 3** on program 1 "MPC" (pad 1 = note 36). Knob **K1 sends CC70** and is mapped to Live's Main volume. Its knobs are one-way (no LED feedback). Remote is on for it in Live.
- **Also seen:** a USB digital piano (model unknown), Blue Yeti USB mic (on Dec 15, 2026, replugging it made **USB Advanced Audio Device** reconnect, so that appears to be its Windows name for both mic and headphone out), **Blue Matrix** Bluetooth headphones (paired to the motherboard's built-in Bluetooth; earlier notes mistook them for the Yeti's headphone out), a TONEX pedal (line-level), monitor speakers, guitar, a bass guitar (bought Nov 2026) and an acoustic drum kit.
- **Onboard audio:** MSI PRO B650M-A WIFI, Realtek, on the MSI Realtek HD Universal Driver 6.0.10007.1. Back jacks: pink mic, blue line in, green out.
- **Display:** LG 4K TV at 3840×2160 with Just Scan on (still 3840×2160 on Dec 17, 2026). An **MSI MP273U** monitor is also connected and appears as an audio output, "4 - MSI MP273U".
- **PC:** AMD Ryzen 9 7900X, 32 GB RAM, Radeon RX 570. `C:` is often nearly full (2.9 GB free on Dec 17, 2026; 56 GB after the Dec 19 cleanup, with EZdrummer 3 installed); see the [main runbook](../../README.md#1-windows-motherboard-graphics-and-rgb).

### Gear suggested but not bought

- **Two-way controller:** Behringer **X-Touch Mini** (~$60; Control Surface = MackieControl). Others: Icon Platform M+, FaderPort 8, X-Touch / X-Touch One, Launch Control XL Mk3, Push 3. Avoid for two-way: Akai MIDImix, Korg nanoKONTROL.
- **Monitor controller** to mute speakers separately: Mackie Big Knob Passive.
- **Lit pad grid:** Push 2 (used), Push 3, Akai APC64, Launchpad Pro MK3.
- **E-drum conversion of the acoustic kit:** mesh heads (Remo Silentstroke, Evans dB One), Roland RT-30 triggers, Roland TM-6 Pro module → SSD5; low-volume cymbals (Zildjian L80, Sabian Quiet Tone). Cheapest good start: TM-6 Pro + triggers on kick and snare.
- **Bass setup for beginners:** action at the 12th fret E 2.4–2.8 mm, A ~2.4, D ~2.2, G 2.0–2.4. Set relief first (~0.3 mm at the 8th fret, quarter-turn truss adjustments), then saddles, then nut. Intonation: fretted 12th sharp → saddle back; flat → forward.

## DAW history

1. **Cubase** with HALion Sonic and the digital piano (Oct 2026).
2. **Pro Tools Ultimate** 30-day trial via Avid Link (Oct 2026).
3. Both uninstalled **Nov 4, 2026**, keeping HALion, TONEX and SSD.
4. **Ableton Live 12 Suite**, bought after an earlier trial; 12.4.16 at first, **12.4.17** since about Dec 13, 2026. Program: `C:\ProgramData\Ableton\Live 12 Suite\Program\Ableton Live 12 Suite.exe`. A bought licence can also be authorized offline with a `.auz` file from the Ableton account page.

## Plug-ins in use

| Plug-in | Notes |
| --- | --- |
| IK **TONEX** (VST3 + standalone "TONEX 2") | TONEX CS 2.2.0 authorized. **MESA/Boogie Reference** collection registered Nov 7, 2026 (see Troubleshooting for the Purchased issue). |
| **Steven Slate Drums 5** (Free) | `SSDSampler5`, kit Deluxe 2 Free. Managed with Steven Slate Audio Center. Used with the **SSD5 (Drumverter)** rack for drum names. User Library preset "SSD Metal Starter - Dry and Tight". |
| **Toontrack EZdrummer 3** 3.1.2 | Bought and installed Dec 19, 2026 (VST3 + standalone), authorized. Core Library: Bright, Main and Tight Room. Managed with Toontrack Product Manager. Install steps: [main runbook](../../README.md#3-plug-ins-and-libraries). |
| **TSE B.O.D.** 3.0.0 (VST2) | Free bass amp. In `Documents\VST2` (Live's VST2 folder) and `C:\Program Files\VstPlugins\TSE AUDIO`. |
| **iZotope Ozone 12 Advanced** 12.2.0 | 10-day trial from Dec 6, 2026. Showed **Missing Authorization** by Dec 16 and was taken off Main; the Punk Master Chain replaced it. |
| **Neural Amp Modeler** 0.8.2 | Free, open-source TONEX alternative. Installed Dec 17, 2026 (VST3 + standalone). |
| **Drumagog 6** 6.0.13 | 7-day Platinum trial from Dec 12, 2026: turns a miked practice pad into drum hits. |
| **zplane PEEL STEMS 2** 2.1.0 demo | Real-time stem separation, ~245 ms delay (Dec 12, 2026). |
| **Separatit** 0.4.0 (standalone) | Removes voices from live audio, ~0.3–0.6 s delay. Needs VB-CABLE, which never got installed. |
| **Punk Drum Chain**, **Punk Master Chain** | Your Audio Effect Racks (User Library → Presets → Audio Effects → Audio Effect Rack). See [Mixing](mixing-and-tone.md). |
| **Ample Bass P** | 7-day demo plus the 4.6 GB library. Removed Dec 19, 2026. |
| HALion Sonic 7, Melodyne 5 | From the Cubase days. HALion's sounds were removed Dec 19, 2026, so download them again before using it. Groove Agent SE was uninstalled the same day. |
| Audio Assault **Amp Locker** 1.6.0 | Not installed; beat3 still references it. |

## Projects

- **demo1** (`Desktop\dev\demo1\demo1 Project`, 1.42 GB, Dec 17–20, 2026): the newest and biggest project, 46 guitar takes plus Guitar FX recordings; `demo1 takes split.als` was the last set open. It exists only in `Desktop\dev`.
- **`Desktop\dev` (Dec 20, 2026, 2.5 GB)** gathers every project for a Google Drive upload that was never confirmed: beat3 Dry, demo1, LiveGuitar (the original crashing `beat3.als`), FreeBass, Clips, Live Recordings and a User Library copy. The Mac migration copies from here: see [`mac/README.md`](../../../mac/README.md#0-before-leaving-windows).
- **beat3** (`beat3.als`): GUITARS group (5 R / 6 L), 3 INT BRK, 7 BASS, DRUMS; TONEX on guitars and bass. Crashes on Ctrl+Alt+M and has TONEX noise (see Troubleshooting).
- **beat3 Dry**: `Documents\Codex\2026-11-12\if-i\outputs\beat3 Dry Project\beat3 Dry.als`, a copy without effects (SSD5 kept), plus `withBell.als` and `withBell rebuilt.als`. The withBell song became **Mango Chili** (cover art: `Documents\Codex\2026-12-06\x20-mango-and-chili\outputs\mango-chili-covers.zip`).
- **Moon Marauder** (`moon.als`, same folder): guitar `Moon Marauder.mp3`, 95 BPM, 3:27, two guitar tracks (the second is the same file two bars later), Drums with SSD5 + Drum Buss. Sections: A 1, B 9, C 17, D 25, Break 41, C 42, D 50, A 67, B 75 (A vs B least certain).
- **moon fill trimmed** (`moon fill trimmed.als`, same folder): the current Moon Marauder set (Dec 16, 2026), 40 bars plus a guitar fade, with Drums, Guitar and Cheap Bass (off). **moon fill trimmed - short cymbals.als** is a copy with every crash and hi-hat note shortened to 1/32, plus the level and master-chain work. Test masters are in `Downloads\level-check` (`moon marauder master 4.mp3` is the last: −10.3 LUFS, peak −0.87 dB).
- Other Moon copies made Dec 12, 2026 by editing the `.als` directly: `moon velocity.als` (re-velocitized), `moon takes.als` / `moon takes loop.als` (165 drum takes), `moon fills.als` (Combo 1–20), `moon fill rec.als`, `moon fill loop.als`, `moon roll.als` (3-stroke roll at 28.4).
- **Playability check (Dec 16):** Moon Marauder's drums have hits a drummer couldn't play (three or four limbs at 2.4.3, 16.1.1, 16.4.1–2 and in the outro crashes; crowded ruffs in bars 17–24 and 32). Nothing was changed.
- Older: Pro Tools sessions "Punk Rock Guitar" and "Guitar Preset"; a guitar MP3 at `Documents\Codex\2026-10-25\cont\outputs\punk rock riff #1.mp3` (was `Untitled.mp3`); TONEX guitar-track instructions at `Documents\Codex\2026-11-05\make\outputs\Ableton_Guitar_TONEX_Instructions.md`.

## Custom tools

### MPK Pad Editor

- Remaps the MPK mini 3 pads by writing programs to the device (SysEx), so recordings store the notes you mean. Source and installer: [`snapshot/desktop/MpkPadEditor`](../../snapshot/desktop/MpkPadEditor).
- **Open:** Vicinae (Win+D) → `mpk`, or Start → MPK Pad Editor. It takes you to desktop 1 and appears in front of Live. Closing the window is enough.
- Draws the whole MPK (knobs, joystick, buttons, display, 25 keys, pad banks A/B) and lights it live as you play. Click a pad to pick a drum; drag pad to pad to swap; **Punk** and **Default** layouts; **Send** with **Apply now** works while Live is open.
- Drum names come from `moon.als`'s Drumverter, so they don't follow other sets. Clicking pads on screen makes no sound.
- Backups of all programs before the first write: `%LOCALAPPDATA%\MpkPadEditor\backups`. Manual fallback: Akai's MPK mini 3 Program Editor (with Live closed). Don't swap pads inside a Drum Rack, or old clips play the wrong drums.

### RetryTake Remote Script

- A Python Remote Script triggered by an MPK pad (learned on first press). In Arrangement it removes the previous take, arms the selected guitar track with Monitor In, and records from 0:00.
- Lives in `User Library\Remote Scripts\RetryTake`; select it in Live's MIDI settings. Restart Live after editing it. The last version was never tested with a real take.

### Ableton Last Set launcher

- Opens the most recently saved `.als`, or loads it into an empty Untitled set if Live is already open. Vicinae → "last set".

### EQ Trainer (Dec 15, 2026)

- A browser ear-training game: match a hidden EQ across 8 bands (63 Hz–8 kHz, ±12 dB), with your own MP3/WAV files. JavaScript + Web Audio on Node: `npm start` in its folder, then http://localhost:8787. Keys: 1 target, 2 your EQ, H hint, Enter submit, N next, Space play/stop.
- It was built in a Claude scratch folder. The Dec 17 note called it lost, but on Dec 22, 2026 it was still there, with all 140 tests passing: `AppData\Local\Claude-Data\claude_pzs8sxrjxfjjc\scratch-workspaces\5f39f95d-38ba-4800-b08c-ebe64f657b3a\cc466206-a77b-4159-89d6-ae57d68ad30b\scratch-2026-12-15-21d671\eq-trainer`. The Claude app deletes old scratch folders, so copy it somewhere durable. It runs on the Mac unchanged (Node).

### a2 (Codex DAW project)

- A Windows-first Rust DAW cloning Live's stock devices, built with Codex in `Desktop\Ableton`. Not a music tool yet. Back up its branches before a reinstall; see the [main runbook](../../README.md#4-desktop-workflow).

### DAW Sync (prototype)

- For swapping tracks with a friend on Cubase: shared tracks go as WAV stems from bar 1 plus a manifest (tempo, time signature, sample rate). Rust server + Python agent `dawsync.py` (push, pull, log, resolve). Incoming tracks arrive read-only as `incoming/<owner>/[LOCKED] Name.wav`; only a track's owner can change it.
- Flags plug-in conflicts (e.g. `--requires ToneX` → use printed audio or ask for a dry stem) and blocks sample-rate mismatches.
- Never tested with real bounces or across two PCs. The source was still on disk on Dec 22, 2026, in `scratch-2026-12-06-25ce0c` beside the EQ Trainer folder above (with SQLite storage, a web UI, version history and chat): copy it before the Claude app cleans it up.

## Desktop workflow for music

- AutoHotkey `NativeDesktops.ahk` keeps **Ableton (maximized) and the MPK Pad Editor on desktop 1**, Rex and TONEX standalone on 2, Firefox/Chrome on 3, Claude/ChatGPT on 4, Obsidian on 6, Zoom on 7, sound settings on 10. Win+1…0 switch desktops; Win+A goes to 4; Win+Q closes the focused window.
- The taskbar auto-hides on desktops 1 (Live), 2 (Rex) and 6 (Obsidian), so they get the full screen; it stays visible on every other desktop (since Dec 21, 2026).
- When an assistant needs to click inside Live, Live has to be on screen: Live's number boxes ignore background clicks.
