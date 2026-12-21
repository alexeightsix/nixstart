# Mixing, tone and mastering

Settings and advice from past chats. Nothing here was checked by ear by the assistant, so treat values as starting points. [Back to index](README.md)

## Levels and gain staging

- **Leave Main at 0 dB** and set levels on the tracks. Aim for the loudest parts to peak around **−6 dB** on Main, leaving headroom for mastering.
- **Moon Marauder (Dec 11):** Main was at −15 dB, which made everything quiet. Now Main 0 dB, Guitar 1 −13, Guitar 2 −37 (40% left), Drums −10; Main peaks about −5.5 dB.
- **Moon Marauder (Dec 16, short-cymbals copy):** order of loudness guitar → drums → bass. Guitar −2.7, Drums −4.4, Bass −12.0 centred, Main 0 dB with the Punk Master Chain. Measured per stem: guitar −15.8 LUFS, drums −18.3, bass −21.1; whole mix −13.5 LUFS before mastering.
- **Monitor Volume:** a Utility named "Monitor Volume", the last device on Main, for listening quieter without touching the mix. It also changes the export, so set it to 0 dB (double-click the Gain knob) or switch it off before exporting. MIDI-map it with Ctrl+M to an MPK knob. (Added Dec 17 to the open, unsaved `moon fill trimmed.als`.)
- **Why drums sound low next to distorted guitar:** distorted guitar is squashed flat, so its average level is high all the time. Drum hits are short spikes with gaps, so they peak as high but sound quieter. Fixes, in order: compress the drums, turn the guitar down rather than the drums up, and cut the guitar where the kick and snare live.
- **Gain tools:** Utility (−∞ to +35 dB; also mono, width, phase), device output knobs, Clip Gain, clip volume envelopes. Put Utility first so the signal hits amp sims around −12 to −6 dB.
- **Effect order:** cleanup EQ → compressor → tone EQ / saturation → reverb / delay. Mastering limiter last on Main.

## Drums

- **Punk Drum Chain** (Audio Effect Rack, Dec 15, 2026; browser search "Punk Drum Chain"): EQ Eight → Drum Buss → Glue Compressor → Saturator, the last two partly blended. Put it after SSD5 instead of a lone Drum Buss. In the short-cymbals copy you later removed its EQ and moved Drum Buss to the end.
- **SSD5 crashes ring too long:** on the Edit page click the crash, turn on **LINK**, then shorten **S** (hold) as well as **R** (release); release alone does nothing while the 5 s hold runs. Dec 16: S 5 s → 0.2 s, R 20 s → 0.8 s; the tail went from audible at 4 s to silent by 2 s.
- **More kick in SSD5:** Kick In −20 → −6 and Kick Out −26 → −12 (Dec 16) gave only about +1–2 dB in the finished mix, because the drum and master compressors and the bass swallow it. Sidechaining the bass to the kick is the next step (not tried).
- **SSD5 punk mix levels (Dec 15):** Kick In/Out −7/−9, Snare Direct/Top −6/−6.5, Toms −13/−12/−11/−9.5, Hat/Ride −11/−10, OH −9.5, Room/Room B/SLR −6/−9/−6.
- **Drum Buss on the Drums track** (after SSD5): Comp on, Drive 20% Soft, Crunch 15%, Boom 20%, Out +3 dB. More kick: raise Boom. More snare snap: raise Transients.
- **EQ Eight on the drum bus:**

  | Band | Type | Setting |
  | --- | --- | --- |
  | 1 | 48 dB high-pass | 30 Hz |
  | 2 | Bell | 80 Hz, +1.5 dB, Q 1.0 |
  | 3 | Bell | 350 Hz, −3 dB, Q 1.2 |
  | 4 | Bell | 4 kHz, +2 dB, Q 0.8 |
  | 5 | High shelf | 10 kHz, +1 dB |

- **Per-drum starting points:** kick HP 30–40 Hz, cut 300–400 Hz, boost 3–5 kHz. Snare +150–200 Hz, cut 400–800 Hz, +5 kHz. Overheads HP 200–400 Hz, tame 3–6 kHz. Per-drum EQ also lives on SSD5's Mix page.
- **SSD5 panning:** the bottom mixer row has a channel per piece with PAN knobs (scroll sideways). A pan does nothing if that piece's fader is at −inf. The overhead and room mics also carry the hats, so lower or narrow them for stronger hat panning. SSD5 puts the ride on the right of the stereo image.
- **Free drum plug-ins:** TDR Nova (dynamic EQ), TDR SlickEQ, TDR Kotelnikov (bus compressor), Klanghelm DC1A, Softube Saturation Knob.
- **Metal kits:** GetGood Drums One Kit Wonder: Metal (about $40, Kontakt Player), EZdrummer with Metal Machine, SSD 5.5 Free (Dry'n Tight kit). EZdrummer 3 was suggested as a paid punk option and bought Dec 19, 2026.

## Guitar and TONEX

- **Blink-182 / Tom DeLonge tone (Oct 25, Pro Tools):** TONEX **Bass 3.8, Mids 6.5, Treble 6.2, Depth 3.5**, Compressor on, Noise Gate on, short room reverb 13%, output +2.2 dB. Amp model Marshall JCM800 with a 4×12; Mesa Dual Rectifier suggested as the next try. Play bridge pickup, volume full, palm-muted power chords.
- Other models used: **Black Angus** (more drive, mids, treble) and **182 Things** (on the GUITARS group in beat3). The MESA/Boogie Reference collection's **Rectify → Modern Triple** covers the Triple Rectifier sound.
- **Save your own TONEX preset:** load a model → tweak → floppy icon next to "TONEX Default" → Save As (e.g. "Mesa Rhythm"). Save an Ableton effect chain as an Audio Effect Rack. (Saving a preset name failed once in Pro Tools; not retried.)
- **Pick noise on a printed guitar MP3** (Guitar 1, Dec 15): Drum Buss with Transients **−0.30** and Drive/Crunch/Boom at 0, then EQ Eight **−4 dB at 3.5 kHz, Q 2**.
- **Free TONEX alternative:** Neural Amp Modeler (open source) plays `.nam` captures of real amps and pedals from TONE3000. Load a capture, add an impulse response for the cab unless the capture includes it.
- **Noise between notes:** TONEX Noise Gate on; raise Threshold until the hiss stops, then lower it or raise Release if notes get cut.
- **Don't stack two TONEX instances** in series; it gets muddy.
- **Panning:** double-tracked rhythm guitars hard left and right; bass and lead in the centre. Two copies of the same recording offset in time aren't a double; record a second take.
- **Solos:** usually single-tracked; double simple melodic ones or add a harmony a 3rd or 5th above. Centre, louder, more mids. Slapback 80–120 ms or a stereo delay; Chorus-Ensemble on a return as a fake double (check Haas delays in mono).
- **Free chorus:** TAL-Chorus-LX, Acon Digital Multiply.

## Bass

- **Punk bass sound:** gritty, mid-forward overdriven Ampeg SVT style.
- **TSE B.O.D. (installed, free):** Drive about 9 o'clock, Blend 50–70%, Presence a little up, Level matched to the bypassed signal. Then a compressor 4:1 with 3–6 dB gain reduction, then EQ: HP about 35 Hz and a small boost at 800 Hz–1 kHz.
- **Parallel trick:** Audio Effect Rack with two chains, clean chain low-passed for the lows, distorted chain high-passed.
- **Keep bass mono and centred.**
- **Recording:** Hi-Z / instrument input (48V off), Monitor In, buffer 128 samples or lower. Active pickups are fine; they run from the bass's battery.
- **Bass amp plug-ins:** free — TSE B.O.D., Ableton Amp + Cabinet (Bass model), Ignite SHB-1 + NadIR, AmpliTube 5 CS, Audio Assault BassTR, Neural Amp Modeler. Paid — IK Ampeg SVT Suite (the punk pick), Neural DSP Parallax / Darkglass Ultra, Softube Bass Amp Room, Kuassa Amplifikation Bass. Waves has only GTR3; Sony has none.
- **Bass instruments (MIDI):** free — Ample Bass P Lite (realistic P-bass), Vital, Surge XT, TAL-NoiseMaker, Live's Operator (sine + a little Saturator for a clean sub). Paid — Modo Bass 2, Trilian, Serum 2.
- **Bass notes:** 4-string tuning **E1-A1-D2-G2** (low E ≈ 41.2 Hz), an octave below the guitar's four lowest strings. On a MIDI keyboard the open low E is note **28**.

## Mastering

- **Punk Master Chain** (Ableton only, Dec 16, 2026; replaced Ozone once its trial lapsed): on Main, EQ Eight (low cut 28 Hz, low shelf 80 Hz −1.5 dB, bell 300 Hz −1 dB, high shelf 9 kHz +2 dB) → Glue Compressor (threshold −12, 2:1, auto release, makeup 1) → Saturator (drive 3, output −2, 50% wet), then a separate **Limiter** with True Peak on (input about +7 dB, ceiling −1 dB). Result on Moon Marauder: **−10.3 LUFS**, true peak −0.84 dB, no clipping. Check exports by measuring them, not just by the meter.
- **iZotope Ozone 12 Advanced** (no longer used) on Main, as the last device: Master Assistant → One-Click while the song plays → target **Punk Rock**. Compare with Bypass / Gain Match; set loudness with the Maximizer. Bypass any other limiter and the extra Compressor on the "1 Master" group if it sounds over-squashed.
- **It's a 10-day trial** (from Dec 6, 2026); after that it inserts silence. By Dec 16 it showed **Missing Authorization**. Export your masters before it ends, or buy it.
- Free alternative: Glue Compressor + EQ Eight + Limiter on Main.

## Music theory asked about

- **D minor pentatonic, box 1 at the 10th fret:** E 10-13, A 10-12, D 10-12, G 10-12, B 10-13, e 10-13 (index on 10, ring 12, pinky 13). D major pentatonic is the same shape at the 7th fret.
- **Intervals in semitones:** minor 3rd 3, major 3rd 4, 4th 5, 5th 7, octave 12. For a bell part in D, +7 or +12 sounded best; +3/+4 sweeter.
- Standard guitar tuning E A D G B E; A4 = 440 Hz.

## Listening to exports

- **VLC** is the pick (plays everything). Screenbox (Microsoft Store) is a nicer-looking VLC; foobar2000 is music-only; MPC-HC is light.
