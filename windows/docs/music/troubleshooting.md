# Troubleshooting

Every audio, MIDI and DAW problem from past chats. Status: **Confirmed** fixed, **Unverified** (fix applied, not tested), or **Open**. [Back to index](README.md)

## Still open

| Problem | What's known | Next step |
| --- | --- | --- |
| Ableton crashes every time you press **Ctrl+Alt+M** (Mixer) in `beat3.als`; also ~4 s after opening it | Crash logs: `0xc0000409` in `ucrtbase.dll`, assertion `AxVariantI.h:20` in Live's UI code. Happens with Amp Locker absent and in safe mode. Only this set. | Use View → Mixer on a copy, or Tab to the Session mixer. Report it to Ableton Support (Live 12.4.16, open beat3.als, toggle Mixer). |
| TONEX white-noise bursts in **beat3** | Bursts every 5–10 s = TONEX demo noise. Blank and new sets are clean. A clean copy **beat3 Dry** (fresh TONEX) was made. | Check whether beat3 Dry is quiet. If not: IK Product Manager → Authorized, TONEX → Restore Purchases, restart Live. |
| MESA/Boogie Reference not under TONEX → Purchased | It's registered in IK Product Manager (Nov 7, 2026). Restore Purchases first failed with **Error 103** until a ToneNET account was set up at tone.net. | Open the Amp Browser → Purchased and confirm it's there. |
| Silent SSD5 bounces of a single drum | Whole-drum bounces had sound; single-note (bell/ride) bounces were silent. Cause unknown. | Record in real time instead: audio track, Audio From = drums, **Post FX**. |
| Front-panel mic jack shows "unplugged" | Back jacks work after the Realtek driver fix. The front panel may not be wired to the JAUD1 header. | Use the back pink jack, or check the case cable. |
| Bass buzzes on fret 1 only | Likely a high 2nd fret. | Check with a fret rocker over frets 1–3, or ask a shop; leave the truss rod alone if a fret rocks. |
| Pro Tools UI tiny at 4K | No per-app scaling on Windows. | Moot: Pro Tools was uninstalled Nov 4, 2026. |

## MIDI and controllers

| Symptom | Cause | Fix | Status |
| --- | --- | --- | --- |
| Drums track input is **gray**; can't arm or record | Live lost the MPK mini after a USB reconnect or sleep (Windows still saw it) | Ctrl+S, unplug the MPK 5 s, replug. If still gray, restart Live with it plugged in. Prevent: plug in directly, turn off USB selective suspend. | Confirmed (twice) |
| Pads / keys don't light anything in Live | Track not armed, wrong input, or **Track** off for the MPK | Arm (or Monitor In), MIDI From = MPK mini 3, All Channels; Settings → Link, Tempo & MIDI → Track on | Confirmed |
| MPK pads don't light up to show a pattern | The MPK pads only light when pressed; Live never sends patterns back | Use a lit-grid controller (Push 2/3, APC64, Launchpad Pro MK3) | — |
| MIDI track makes no sound | No instrument on the track, or Monitor set wrong | Load an instrument/kit; Monitor **Auto** | Confirmed |
| MPK keys silent on a bass patch | Sub-bass sample too low to hear | Replaced with Ample Bass P | Unverified by ear |
| USB keyboard does nothing in Pro Tools | MIDI Input Devices list empty | Setup → MIDI → Input Devices, tick the keyboard | Confirmed |
| Pro Tools: HALion missing from the insert list | Track was mono; HALion Sonic is stereo-only | Make the instrument track stereo | Confirmed |
| Cubase: keyboard silent | No instrument / monitor off / port not in All MIDI Inputs | Add HALion Sonic, Monitor on, Studio Setup → MIDI Port Setup | Unverified by ear |

## Audio input and output

| Symptom | Cause | Fix | Status |
| --- | --- | --- | --- |
| No guitar sound / meter doesn't move | Track listening to **Input 1** or stereo 1/2; the guitar is in **Input 2** | Audio From = Ext. In → **2** (mono). Pro Tools: also turn on **I** (Input Monitor) | Confirmed (several times) |
| Drums missing from exports | Drums output set to **Ext. Out** instead of Main | Audio To = **Main** | Confirmed |
| Clips go gray while armed | Monitor = In | Monitor **Auto** | Confirmed |
| Hear playback on both headphones and speakers | The Scarlett Solo 3rd Gen sends the same signal to both with one knob | Switch speakers off, or add a monitor controller (e.g. Mackie Big Knob Passive) | — |
| Want the Yeti or another USB device as output | One ASIO driver = one device | Best: Focusrite ASIO for in and out. Otherwise MME (~279 ms latency) or ASIO4ALL with both devices (~44 ms at 512 samples) | Confirmed settings |
| No sound at all after a crash (Dec 14) | Live 12.4.17 reopened a blank set, and FlexASIO was outputting to the Focusrite in exclusive mode while the Scarlett wasn't being used | FlexASIO output → **Speakers (USB Advanced Audio Device)**, input → Realtek **Line In** (blue jack), both shared mode; reselect FlexASIO in Live and check with Test Tone | Confirmed |
| Yeti has a light but isn't listed by name in Windows | It appears to show up under the generic name **USB Advanced Audio Device** | Use **Speakers (USB Advanced Audio Device)** for its headphone jack and **Microphone (USB Advanced Audio Device)** for its mic. After replugging, reselect FlexASIO in Live | Identified by replugging; sound not yet confirmed |
| TP-Link Bluetooth USB Adapter shows an error (Code 31) | Windows runs only one Bluetooth adapter at a time, and the motherboard's **RZ616** is already active (System log, BTHUSB event 6) | Use the built-in one and unplug the TP-Link stick. To use the stick instead, disable the RZ616 in Device Manager and pair again | Cause confirmed |
| Bluetooth headphones missing in Live | Not offered under ASIO4ALL or Focusrite ASIO | Connect them in Windows, set the FlexASIO output to **Headphones (Blue Matrix)** (not the Headset/Hands-Free entries) with Exclusive off and `wasapiAutoConvert = true`, then reselect FlexASIO in Live. Expect extra delay: listening only, not recording | FlexASIO driver test passed; not yet heard in Live |
| Windows volume slider does nothing in Live | Live is on **Focusrite USB ASIO**, which bypasses the Windows mixer | Use the Solo's knob, or a Utility ("Monitor Volume") at the end of Main, set back to 0 dB before export. With FlexASIO in shared mode the Windows slider works | Confirmed (Dec 17) |
| Crackling with FlexASIO even at 512 samples | Input and output on two different USB devices (Yeti in, Focusrite out), each with its own clock | Use one device for both, or Line In + one output | Confirmed (Dec 12) |
| ASIO4ALL buffer change ignored | Live kept 512 samples whatever the ASIO4ALL panel said | Switched to FlexASIO | Open |
| Assumed FlexASIO but Live was on MME/DirectX | Driver Type had been changed | Check Settings → Audio → Driver Type before debugging levels or latency | Confirmed (Dec 16) |
| Want to hear a line source (e.g. a monitor's headphone out) through Windows | — | Plug it into the blue Line In; Sound → Recording → Line In → Listen → **Listen to this device**, level ~50. Doesn't work while Live holds the output in exclusive mode | Confirmed (Dec 12) |
| Onboard mic / line-in missing in Windows | Realtek chip on a generic driver | Installed MSI Realtek HD Universal Driver 6.0.10007.1 | Confirmed |
| Line source distorts in the mic jack | Mic jack expects mic level | Use the blue Line In (back) or the Focusrite | — |

## Plug-ins

| Symptom | Cause | Fix | Status |
| --- | --- | --- | --- |
| TONEX not in Live's plug-in list | VST3 system folder not enabled | Settings → Plug-Ins → **Use VST3 Plug-In System Folders** → Rescan | Confirmed (used since) |
| VST2 plug-in (B.O.D.) missing | VST2 off, no folder set | Settings → Plug-Ins → **Use VST2 Plug-In Custom Folder** on, folder `Documents\VST2` → look under Plug-Ins → VST | Confirmed |
| One TONEX, no output | Track input stereo 1/2, guitar on input 2 | Mono input 2 | Confirmed |
| TONEX needs dragging twice / opens two copies | Drag-and-drop unreliable | Double-click TONEX in the browser; reopen its window with the wrench icon; delete any duplicate | Confirmed |
| Ample Bass P silent with a red error | Sample library missing | Downloaded the 4.6 GB library and linked it; reload in Live. Still a 7-day demo. | Confirmed in standalone |
| Ozone module plug-ins not found | Live didn't rescan | Settings → Plug-Ins → Rescan | — |
| Ozone stops working | 10-day trial ended (inserts silence) | Buy or re-authorize; export masters before it ends | — |
| Ozone shows **Missing Authorization** | 10-day trial over (Dec 16) | Can't be fixed without signing in or buying; use the Punk Master Chain | Confirmed |
| NAM installer wouldn't start from Claude | It's unsigned and needs admin; auto mode refused it until you asked directly | Installed from the terminal with `/SILENT` once you asked | Fixed (Dec 17) |
| SSD5 crashes ring for seconds after shortening Release | The **S** (hold) time, 5 s, runs before release | Shorten S too (0.2 s), with LINK on | Confirmed (Dec 16) |
| Amp Locker missing in beat3 | Not installed | Installer kept at `Documents\Codex\2026-11-14\is-t\outputs\AmpLockerWin.exe` | Open |

## Ableton editing and timing

| Symptom | Cause | Fix | Status |
| --- | --- | --- | --- |
| Guitar feels off-time in sections (Moon Marauder) | The recording is steady at 95 BPM; **warp markers on every bar** sped up/slowed bars 16–19 and 63–66 and shifted 20–63 | Turned Warp off, project at 95 BPM. Drums/markers around bars 17–66 may now need nudging. | Unverified by ear; not saved |
| Takes start mid-bar | Loop start was off-grid (10.3.3) | Set loop start 11.1.1, length exactly 16 bars | Confirmed |
| Stretched MIDI clip repeats | Clip Loop on | Turn clip Loop off, then drag | Confirmed |
| Loop is 4 bars + a 16th | Length 4.0.1 | Set it to 4.0.0 | Confirmed |
| Clicking a note deletes it | Draw mode (B) is on | Press B to leave Draw mode; Ctrl+Z | Confirmed |
| Piano roll shows C1/D1 instead of drum names | Plain SSDSampler5 without the Drumverter rack, or names toggle off | Add the SSD5 (Drumverter) rack; toggle Show Names in MIDI Note Editor; Fold off | Confirmed |
| Auto Pan does nothing | Tremolo mode, silent source, or track off/soloed elsewhere | Mode = Panning; check the source; click the gray track button | Confirmed |
| SSD5 hi-hat pan does nothing | Hi-Hat fader at −inf; overheads carry the hats | Raise the fader; lower/narrow OH and room | Confirmed |
| Letter shortcuts don't work | Computer MIDI keyboard (M) on, or focus elsewhere | Press M; click the Arrangement | — |
| Menu bar / right-click menus don't respond | Full screen hides the menu bar | F11, or use the shortcut | Confirmed |
| Lost unsaved work after restart | Not saved; crash recovery stale | Backup folder (10 versions); save often | Partly recovered |
| Pro Tools shows only gray | Edit window hidden | Window → Edit | Unverified |

## PC and desktop

| Symptom | Cause | Fix | Status |
| --- | --- | --- | --- |
| MPK Pad Editor / Last Set launcher don't open from Start or Vicinae | Installed from inside the Claude app, which uses a private AppData copy | Reinstall from your own terminal | Confirmed |
| MPK Pad Editor opens out of sight | The desktop rule moved it to desktop 1 while you stayed elsewhere | Launcher now takes you to desktop 1 | Confirmed |
| MPK Pad Editor slow (10–20 s) or misses programs | SysEx replies arrive in pieces | Reassembly + persistent connection; reads in 0.1 s | Confirmed |
| Ozone installer triggers an AutoHotkey "Access is denied" | Script couldn't inspect an elevated window | Script skips such windows; reload it | Confirmed |
| Win+1 opens Firefox instead of switching desktop | The desktop hotkey script isn't running | Restart "Native Desktop Hotkeys" from the Startup folder | — |
| TV crops window edges | TV overscan | LG TV → Picture → Aspect Ratio → **Just Scan** on | Confirmed |
| PC freezes ~1 s when opening Chrome | Not CPU or disk load | Try turning off Chrome's graphics acceleration | Unverified |
| `C:` almost full; builds fail | Rust `target` folders (13 GB+), Codex worktrees, hibernation file, Recycle Bin | Delete `target`/`debug`/`release` folders (they rebuild), empty the Recycle Bin; hibernation is already off | Recurring (2.9 GB free on Dec 17; 59.6 GB after cleanup on Dec 19) |
| Ableton shows "Report a Crash" after restarting (Dec 17, 11:21) | Unknown; Live reopened the set with unsaved changes | Check recent edits are still there before saving | Open |
| Rust build error LNK1104 (DAW Sync) | Path over 260 characters | Short `CARGO_TARGET_DIR` (e.g. `C:\dawsync-build`) | Confirmed |
