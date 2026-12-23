# Custom synths

Sixteen SuperCollider synths that Bandstand plays exactly like Sonic Pi's own.
They appear in every synth list, marked with a sliders icon, can be
favorited, take the same ADSR, amp, pan and fx, and their envelopes follow the
BPM. A config names one the way it names a built-in: `"synth": "moog_bass"`.

| Role | Synth | Sound |
|------|-------|-------|
| Bass | `moog_bass` | Three detuned saws through a Moog ladder filter, thickened by chorus |
| | `fm_bass` | Sine FM with a feedback modulator and a sub an octave down: a bright attack that settles |
| | `pluck_bass` | A plucked Karplus-Strong string, its filter following its own loudness |
| Keys | `tall_upright` | A very tall upright piano, close-miked: long bass strings, long sustain and dense overtones |
| | `e_piano` | An electric piano from two pulse waves, darkening as each note fades |
| | `cheap_piano` | A hammered piano from three slightly detuned comb-filter strings |
| | `harpsichord` | Two plucked strings an octave apart |
| | `reed_organ` | A buzzing reed organ, its resonance opening with the note |
| Pad | `soft_pad` | Two sines, one with vibrato, gently distorted, with a wandering tremolo |
| | `pwm_strings` | Prophet-5 style strings: two pulse waves with fast width modulation |
| Lead | `violin` | A bowed string: pulse-width movement, a scratchy attack, then vibrato |
| | `cs80_lead` | Detuned saws that glide up into each note, with vibrato |
| | `electric_guitar` | A clean electric guitar: a modelled stiff string heard through a pickup |
| Mallet | `marimba` | A struck wooden bar, modelled from the vibration modes of a beam |
| | `steel_drum` | A steel pan: a fundamental and octave that bloom, over metallic resonances |
| | `tubular_bell` | Seven inharmonic partials ringing for seconds |

Percussive ones (plucks, mallets, pianos) are set by their peak and sound a
little quieter than the sustained ones, as Sonic Pi's own `:pluck` and `:piano`
do.

## What is here

| Path | What |
|------|------|
| `synths.scd` | The source: every synth, and the build |
| `tall_upright.scd` | The `tall_upright` piano and its settings, which `synths.scd` builds |
| `audition.scd` | Plays `tall_upright` from a MIDI keyboard, every setting on a slider |
| `compiled/bandstand-<name>.scsyndef` | What Sonic Pi loads (built from `synths.scd`, committed) |
| `synths.json` | The list Sonic Pi registers, with each synth's controls and defaults (built, committed) |
| `LICENSE` | GPL-3.0, which covers this folder |

At startup [`lib/lib-synths.rb`](../lib/lib-synths.rb) loads `compiled/` into
Sonic Pi's audio server and adds each synth in `synths.json` to Sonic Pi's synth
list. Playing them needs no SuperCollider. If the folder is missing or will not
load, Bandstand logs why and carries on with Sonic Pi's synths; a config that
names a custom synth then plays a built-in one instead and says so in the UI.

## Rebuilding

Only needed after changing `synths.scd`. With
[SuperCollider](https://supercollider.github.io) installed:

```bash
/Applications/SuperCollider.app/Contents/MacOS/sclang synthdefs/synths.scd
tests/run synths
```

Then restart Sonic Pi, which loads the compiled files once per session. The
build is reproducible (the same source gives the same bytes), so an unchanged
synth shows no diff.

## Tuning the piano

`tall_upright` is a model, not samples, and each of its settings (brightness,
sustain, stiffness, aftersound, sympathetic strings, hammer noise, stereo
width...) is a number in a table at the top of `tall_upright.scd`. To tune it
by ear, open `audition.scd` in the SuperCollider IDE, click inside the outer
parentheses and press Cmd-Return: a window puts every setting on a slider while
you play a MIDI keyboard, sustain pedal included. **Print settings** writes the
table to paste back into `tall_upright.scd`; then rebuild as above. The
settings change how loud the piano is, so check its `gain`, beside the table,
against Sonic Pi's `:piano` at the same notes and amp.

Each `tall_upright` note costs about twice what one of Sonic Pi's `:hollow`
notes does, so a long pedalled passage is the place to watch Sonic Pi's CPU.

To add a synth, call `synth.(...)` in `synths.scd` with a `voice` function; the
wrapper around it supplies Sonic Pi's controls and envelope. Keep to the rules
at the top of the file — no look-ahead limiters or compressors, no built-in
reverb, no gate-held envelopes — and set its gain by ear against Sonic Pi's own
synths at the same notes. `tests/run synths` checks that the manifest and the
compiled files agree and that the name does not clash with a built-in.

## Left out on purpose

From the same collection:

- a **waveguide double bass** — its delay line makes every note sound
  30–60 ms late;
- a **waveguide flute** — its pitch cannot rise above about 375 Hz at Sonic
  Pi's block size;
- a **string ensemble** — its level depends on a limiter, which adds 10 ms of
  look-ahead delay;
- a **drawbar organ** — Sonic Pi already has `:organ_tonewheel`;
- an **FM Rhodes** — Sonic Pi's `:rhodey` is the same design.

## Licence and credits

GPL-3.0 (see `LICENSE`), unlike the rest of Bandstand. `tall_upright` was made
for Bandstand; every other synth is adapted from
[SCLOrkSynths](https://github.com/SCLOrkHub/SCLOrkSynths) by the Santa Clara
Laptop Orchestra. The original designers are Nick Collins, Josh Mitchell,
jeff and James McCartney, Zé Craum, Nathan Ho, Mike Hairston and nicolaariutti;
`synths.scd` names each synth's author and original file, and lists every change
made for Bandstand.
