# Ableton how-to

Answers from past chats, grouped by task. Live 12.4 Suite on Windows. [Back to index](README.md)

## Shortcuts you've asked about

| Action | Keys |
| --- | --- |
| Play / stop | Space |
| Jump to start | Home |
| Arrangement record | F9 |
| Session ↔ Arrangement | Tab |
| Device view ↔ clip view | Shift+Tab |
| Draw mode (click = add note; clicking a note **deletes** it) | B |
| Mute / unmute selected notes or clip | 0 |
| Quantize / quantize settings | Ctrl+U / Ctrl+Shift+U |
| Snap on/off · finer / coarser grid | Ctrl+4 · Ctrl+1 / Ctrl+2 |
| Loop to selection (or toggle loop) | Ctrl+L |
| Split clip / join clips | Ctrl+E / Ctrl+J |
| Duplicate | Ctrl+D |
| New MIDI track / new MIDI clip | Ctrl+Shift+T / Ctrl+Shift+M |
| Bounce to new track (Live 12.2+) | Ctrl+B |
| Show take lanes | Ctrl+Alt+U |
| MIDI map mode / key map mode | Ctrl+M / Ctrl+K |
| Computer MIDI keyboard on/off | M |
| Export audio | Ctrl+Shift+R |
| Settings | Ctrl+, |
| Open recent set | Ctrl+Shift+O |
| Second window | Ctrl+Shift+W |
| Info View (hover help) | Shift+? |
| Exit full screen (menu bar is hidden in full screen) | F11 |

If letter shortcuts do nothing, click into the Arrangement first and make sure the computer MIDI keyboard (**M**) is off.

## Zoom and navigation

- **+ / −** zoom time; **Ctrl+wheel** zooms at the mouse; drag up/down on the time ruler to zoom.
- **Z** zooms to the selection, **X** undoes that zoom, **W** fits the whole clip/song, **H** fits the used rows (piano roll) or the tracks (Arrangement).
- **Alt+wheel** changes track height. **Ctrl+= / Ctrl+−** scales the whole UI.
- In the piano roll: **Ctrl+PgUp/PgDn** scrolls left/right, **PgUp/PgDn** up/down. **←/→** moves the cursor one grid step, but moves notes if any are selected (press Esc first).
- **Ctrl+Alt+E** opens the piano roll in its own window; double-clicking the track name enlarges the editor.
- The clip editor has its own timeline: Arrangement bar 16 can be clip bar 92. Drag across the editor ruler → Z.
- **Follow** (arrow left of the song position) auto-scrolls during playback; it pauses when you scroll by hand. Settings → Follow Behavior picks Scroll or Page.
- Jump between sections by key: **Ctrl+K** → click the next/previous marker arrows (under **Set**, top right) → press a key → Ctrl+K. Turn **M** off so letters don't play notes. Launch quantization **Ctrl+0** = none, **Ctrl+9** = 1 bar.
- Track controls can't move to the left side in Live 12. Narrow them with **View → Arrangement Track Controls**.
- The second window (**Ctrl+Shift+W**) can't be put on a different Windows virtual desktop; Windows refuses the move.

## Loops and clip length

- **4-bar loop:** Ctrl+4, drag over 4 bars, Ctrl+L. Or type 4 in the loop-length box right of the Loop button (it should read 4.0.0, not 4.0.1). A loop starting at 5.1.1 with length 4 ends at the start of bar 9.
- **Clip loop:** double-click the clip → Clip View → Loop on → Length 4.0.0.
- **Stretching a MIDI clip repeats the notes:** turn the clip's **Loop** off, then drag the right edge.
- **Lengthen a drum loop:** Clip panel **Duplicate** doubles it.

## MIDI editing

- **Fixed grid / counting:** right-click the grid → Fixed Grid → 1/16. Count: 1 = 1.1.1, e = 1.1.2, & = 1.1.3, a = 1.1.4, 2 = 1.2.1.
- **Notes exactly one grid cell long:** Fixed Grid 1/16, Ctrl+4 on, Draw mode (B) and click. To fix existing notes: Ctrl+A → Ctrl+Shift+U → tick **Quantize Note End**, 100%.
- **Automatically while recording:** Edit → **Record Quantization → 1/16** snaps note starts. A **Note Length** MIDI effect before the drums, in Sync mode at 1/16, makes every hit *sound* one 16th long (the clip keeps your played lengths). Live can't lock note lengths.
- **Quantize:** select notes → Ctrl+U. Settings: 1/16, Start, 100% (70–80% keeps some feel). Menu: Edit → Quantize.
- **Mute a drum lane:** Shift-click (or click) the drum name to select all its hits → **0**.
- **Search drum rows (e.g. "floor"):** the 🔍 button left of **Fold**, then type. Fold (**F**) hides rows without notes. *Not verified whether Ctrl+F also works there.*
- **Start playback from a spot:** Shift-click the beat ruler above the MIDI editor.
- **Velocity fade-in for a fill:** select the notes → in the bar under the velocity lane (Velocity · Randomize · Ramp · Deviation), set **Ramp** first box = first note's velocity, second = last note's (e.g. 30 → 127). Reverse for a fade-out. Or **Ctrl+drag** a line across the velocity dots.
- **Harmony on MIDI:** **Chord** MIDI effect, Shift 1 = the interval.
- **Drum names in the piano roll (SSD5):** they come from the **SSD5 (Drumverter)** rack, not SSD5 itself. Get "Ableton Live.adg" from drumverter.com (engines → SSD5), drop it just left of SSDSampler5. Default SSD5 notes: B0 kick (left), C1 kick, D1 snare, F#1 closed hi-hat. If names don't show, toggle the rack's **Show Names in MIDI Note Editor**. A copy of the rack is saved in your User Library as `SSD5 Drumverter source.als`.

## Programming drums

- Quick beat: MIDI track + a kit → right-click a slot → Insert MIDI Clip → B → kick on 1 & 3, snare 2 & 4, hats on every 8th.
- Punk workflow: 2-bar verse beat + 2-bar chorus beat → Ctrl+D to repeat → make the last bar a fill → crash on the next downbeat. Write one beat per song section letter and copy it wherever that letter returns.
- Helpers: SSD5 **Grooves** tab (drag a groove to the track), Live's **Generate** (Rhythm) and **Transform → Randomize**, or play the MPK pads and Ctrl+U.
- Metal: 150 BPM, 8th hats, snare 2 & 4, kick 1 & 3 plus double-kick fills, crash on section starts, vary velocities. A starter preset **SSD Metal Starter - Dry and Tight** is in your User Library.
- **Fills and rudiments:** grooves (`.agr`, e.g. your "3 stroke roll" and "4 Stroke roll with accents") can't be dropped into the note editor; drag them onto an empty Arrangement lane. A groove on a straight 1/16 grid won't make a roll. Save reusable fills as clips in User Library → Clips.
- **Move a drum to another row without scrolling:** select the notes → Clip View → Pitch & Time → **Transpose** by the offset. Clicking a row's key in the piano roll selects all its notes (Shift-click adds rows); **Set Length** there (e.g. 1/32) shortens them all, handy for one-hit crashes and hats.
- **Hide unused drum rows:** Fold shows only rows with notes, so put a muted placeholder note on each drum you want to keep visible.
- One MIDI track per kit; mix inside SSD5's mixer. Route single drums to their own audio tracks only if you need Ableton effects on them.

## Recording

- **Guitar/bass track:** Audio From = Ext. In → **2** (mono input 2, where the instrument is plugged in), Monitor **In**, arm. Buffer 128 samples or lower for playing through amp sims.
- **MIDI keyboard:** Settings → Link, Tempo & MIDI → MIDI Ports → turn **Track** (and **Remote** for mapping) on for the device. Track MIDI From = the keyboard, All Channels. Monitor Auto + arm, or Monitor In without arming to just play. The MIDI indicator is at the top right.
- **Hear existing clips while armed:** Monitor **Auto**, not In (In silences the clips).
- **Overdub onto existing drums:** turn on **MIDI Arrangement Overdub** (the + next to Record). To keep new hits separate, make a new MIDI track with MIDI From = MPK mini 3 and MIDI To = the Drums track, and arm only that.
- **Punch in/out:** Arrangement → select the section → Ctrl+L → turn on Punch-In and Punch-Out (either side of the Loop switch) → arm → start a few bars early → F9. Count-in: metronome dropdown → Count-In.
- **Take lanes / comping:** Loop + Punch-In + Punch-Out on, arm, record once; every loop pass is a new take lane and the newest plays. Older takes are never overwritten. Show lanes with **Ctrl+Alt+U**. Select part of a lane → **Enter** copies it to the main lane. Draw mode (B) and clicking a lane section also works. ↑/↓ moves the selection between lanes; the speaker icon auditions a lane. Cycling takes was given as Ctrl+Shift+↑/↓ in one answer and Ctrl+↑/↓ in another; check Live's Info View.
- **Options → Reduced Latency When Monitoring** is on (since Dec 12, 2026); keep it on when playing through amp sims.
- **Drum pad → MIDI (Drumagog):** mic a practice pad (Yeti, cardioid, side-on), EQ Eight (HP 150 Hz, +4 dB at 3 kHz, LP 10 kHz) → Gate (−24 dB) → Drumagog 6 in Drum mode (threshold −19 dB, retrigger 10 ms). A MIDI track with MIDI From = the audio track → Drumagog 6 records the hits as notes. Live mode cuts the delay to 2 ms but greys out Retrigger.
- **Hands-free record:** Ctrl+M → click Record → press a pad/pedal → Ctrl+M. Your custom **RetryTake** script does "drop last take and record again from 0:00" on an MPK pad (see [Gear and setup](gear-and-setup.md#retrytake-remote-script)).

## Audio clips: warp, timing, pitch

- **Can't stretch a clip / ruler shows seconds:** Warp is off. Clip View → Sample → **Warp**; mode **Beats** for drums, **Complex Pro** for melodic parts.
- **Unclicked recording:** right-click the first downbeat → **Set 1.1.1 Here** → **Warp From Here**. Live 12 also has **Tempo Follower**. Bars = seconds × BPM ÷ 240 in 4/4.
- **Warp markers can wreck timing:** markers on every bar made Moon Marauder speed up and slow down (see [Troubleshooting](troubleshooting.md)). If a recording is steady already, turn Warp off and set the project tempo to match.
- **Quantize guitar audio:** warp markers on the grid (1/8 or 1/16).
- **Find a note:** put the **Tuner** device on the track.
- **Transpose audio:** Clip View → Sample → **Transpose** (semitones) and Detune (cents), with Warp on in Complex Pro (with Warp off, length changes). To D: C +2, C# +1, D# −1, E −2, F −3, F# −4, G −5, G# ±6, A +5, A# +4, B +3.
- **Octave down (e.g. guitar as bass):** **Shifter**, Pitch mode, Coarse −12 st, Dry/Wet 100%, placed **before** the amp sim. Or per clip: Warp on, Transpose −12.
- **Retune one SSD5 drum:** not by moving its MIDI note (each note is a different drum). SSD5 Edit page → select the piece → Tune.

## Tracks, groups, effects

- **Move effects to a group:** drag the device's title bar onto the group track name, or Ctrl+X / Ctrl+V into the group's device view.
- **Effect on one clip only:** put it on the track and automate **Device On** per clip.
- **Per-clip sends:** Session clip Envelopes → Mixer → Send A. Arrangement: right-click the send → Show Automation.
- **Move several faders:** Ctrl-click track headers, then move one fader.
- **Remove a device:** Shift+Tab → click its title bar → Delete.
- **Auto Pan-Tremolo** must be in **Panning** mode (not Tremolo) to pan: Amount 100%, Phase 180°, sine, rate in Hz or synced. For panning at specific moments, automate the track pan instead.
- **Arrangement vs Session:** drag a Session clip by its name, press Tab, drop it in the Arrangement. If a Session clip overrides the Arrangement on a track, click **Back to Arrangement**.

## Bouncing and exporting

- **MIDI → audio:** **Bounce to New Track** (Ctrl+B) keeps the MIDI; **Bounce Track in Place** replaces it; Freeze → Flatten is the older way. Leave a bar or two of tail. SSD5 bounces came out silent once; recording in real time (new audio track, Audio From = the drums track, **Post FX**) works around it.
- **Export MIDI:** click a MIDI clip → File → **Export MIDI Clip** (Ctrl+Shift+E). One clip per file, so one track per file; to get a whole track, select its range and press **Ctrl+J** (Consolidate) first, then Ctrl+Z afterwards. The file has notes, velocity and timing only; drum notes keep SSD5's numbering.
- **Export one track:** in the Export dialog pick it under Rendered Track; Live adds the track name to the file name. The choice is remembered even if you cancel, so set it back to **Main**. A time selection in the Arrangement sets Render Start/Length, so check them (Moon Marauder: 1.1.1, length 43).
- **Export MP3:** select the whole song in the Arrangement (otherwise only the loop range exports) → Ctrl+Shift+R → Rendered Track **Main** → check Render Start/Length → Encode MP3 **On** (320 kbps), PCM off → Export.
- **Stems:** Rendered Track = **All Individual Tracks**. For a collaborator, send dry guitar (before TONEX), bass, drums and a full-mix reference, all starting at bar 1. **File → Collect All and Save** gathers a set's audio.
- **Copy a set without its effects:** that's how `beat3 Dry` was made (see [Gear and setup](gear-and-setup.md#projects)).

## Saving and recovery

- Ctrl+S often. Live 12 opens a blank set on launch; use **Ctrl+Shift+O**, double-click the `.als`, or the **Ableton Last Set** launcher.
- Lost work: the set's `Backup\` folder keeps up to 10 earlier saves (File → Open Live Set → Backup → Save Live Set As). Crash-recovery files may be stale. Recorded and bounced audio survives in `Samples\Recorded` and `Samples\Processed\Bounce`.
- **Launch Live without third-party plug-ins:** hold **Alt** while it starts until the splash closes.

## Mapping controls

- **MIDI:** Ctrl+M (or the MIDI button, top right) → click a control → move a knob/press a pad → Ctrl+M. Needs **Remote** on for the device in Settings → Link, Tempo & MIDI. Your MPK knob **K1 (CC70)** is mapped to Main volume this way (confirmed).
- **Computer keys:** Ctrl+K → click a control → press a key → Ctrl+K.
- Live has no per-mode mappings; use different MIDI channels or presets on the controller instead.

## Controlling Live from code

- Options: Max for Live (Live Object Model), Python Remote Scripts (unofficial; RetryTake is one), and **AbletonOSC** (LOM over OSC). Showing/hiding take lanes isn't exposed; send Ctrl+Alt+U instead.
- Max for Live can't create group tracks from code.

## Licensing

- Major Live upgrades are paid; the free 11 → 12 upgrade was a one-off promotion.
- Authorizations can't be removed, and the trial works once per PC (a new email doesn't reset it). Buy, download the purchased edition, authorize. Change the account email in your Ableton account's Personal Details.
