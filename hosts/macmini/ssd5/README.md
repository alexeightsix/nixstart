# Steven Slate Drums 5

Install it with [`hosts/macmini/drums.sh`](../drums.sh). It was SSD5 Free (`SSDSampler5`, kit Deluxe 2 Free) before,
and the saved sets use it 28 times. Shortcuts below are the Mac ones.

**Bring over from the old PC** (only copies): `Desktop\SSD5\ssd5-settings.ssd5kit`, `moon-ssd5.ssd5kit`,
`SSD5Library\DrumKitPresets\User.lib\test.ssd5kit` and `Desktop\moon-midi.mid`. The Drumverter rack is
`SSD5 Drumverter source.als` in the old User Library. `SSD Metal Starter - Dry and Tight.vstpreset`
is in this folder: copy it to `~/Music/Ableton/User Library`.

## Playing and editing
- **Drum names in the piano roll** come from the **SSD5 (Drumverter)** rack, not SSD5. Get
  "Ableton Live.adg" from drumverter.com (engines → SSD5) and put it just left of SSDSampler5. If names
  don't show, toggle the rack's **Show Names in MIDI Note Editor** and turn Fold off.
- **Default notes:** B0 kick (left), C1 kick, D1 snare, F#1 closed hi-hat.
- **Grooves** tab: drag a groove to the track.
- **Retune one drum:** Edit page → select the piece → Tune. Moving its MIDI note picks another drum.
- One MIDI track per kit, mixed inside SSD5. Route single drums out only if they need Live's effects.
- An exported MIDI clip keeps SSD5's note numbers.

## Mixing
- **Punk levels (Dec 15):** Kick In/Out −7/−9, Snare Direct/Top −6/−6.5, Toms −13/−12/−11/−9.5,
  Hat/Ride −11/−10, OH −9.5, Room/Room B/SLR −6/−9/−6.
- **More kick:** Kick In −20 → −6 and Kick Out −26 → −12 gave only 1–2 dB in the mix, because the
  compressors and bass swallow it. Next to try: sidechain the bass to the kick.
- **Drum Buss after SSD5:** Comp on, Drive 20% Soft, Crunch 15%, Boom 20%, Out +3 dB. Raise Boom for
  kick, Transients for snare. The Punk Drum Chain rack goes in the same place.
- **Panning:** the bottom mixer row has a PAN knob per piece (scroll sideways). It does nothing if that
  fader is at −inf. Overheads and rooms carry the hats too: lower or narrow them.

## Problems
| Problem | Fix |
| --- | --- |
| Crashes ring too long | Edit page → crash → **LINK** on, then shorten **S** (5 s → 0.2 s) as well as **R** (20 s → 0.8 s) |
| Hi-hat pan does nothing | Raise the Hi-Hat fader; lower or narrow OH and room |
| Bounces of a single drum are silent | Cause unknown. Record in real time: new audio track, Audio From = drums, **Post FX** |
