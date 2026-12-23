# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Rule one: nothing may jeopardize performance

Bandstand is played live. A late beat, a dropout or a frozen tablet mid-set is heard and cannot be taken back, so real-time performance comes before every convenience and feature, and is never traded away quietly.

> **Notify-first rule.** Before any change that could cost performance in one of the three places below, **STOP and tell Garen first**: name the risk, give figures where it can be measured, and get explicit sign-off before going ahead.

1. **Timing on Sonic Pi's audio thread** — `play_cue`, `play_drum`, `play_bass`/`play_chords`/`play_tonal_instrument`, the MIDI live loops, and `fx_chain` as called inside them. At risk from per-beat allocations, extra function calls, extra `get`/`set` (every `get` sleeps 1 ms in Sonic Pi 5, `wait_for_threads` in `event_history.rb`), and any I/O or `puts`.
2. **Load on the audio engine (SuperSonic)** — every note is a synth on the server, and so is every fx entry, for as long as its block runs. At risk from a new or heavier synth (a `tall_upright` note costs about twice a `:hollow` one), longer sustains, releases or pedalled passages (more voices sounding at once), longer fx chains, and a config that moves a section onto a heavier synth. Measure CPU before and after — the audition window's readout, or timing an offline render with many voices held — and give the figures.
3. **Message load on the tablet** — the Android tablet running Open Stage Control is the weakest link for anything OSC. At risk from more messages per beat or per gesture, bursts (sending faster without sending fewer), and large payloads (UDP's limit is about 64 KB). Cut the number of messages — send many values in one, as `/kick_beats_v` and `/bass_points` do — and confirm on the tablet, since a desktop absorbs bursts the tablet cannot.

Where the cost falls:
- **Critical path** — `play_cue`, `play_drum`, `play_bass`/`play_chords` (via `play_tonal_instrument`), and the MIDI live loops run on the audio thread. Minimize `get`/`set` calls, avoid unnecessary function calls and per-beat object allocation, and prefer hoisting stable values into locals before the loop over re-reading them each beat (the loop only needs to re-read fields that change live mid-loop, e.g. `on`/`amp`).
- **Non-critical** — `live_loop :osc_monitor`, initialization, and all `init_osc_*` functions are event-driven or one-shot, so their cost does not touch the audio thread's timing. What they send still counts toward the tablet's load (3).
- **Effects ordering** — the order of entries in `fx` arrays affects both latency and sound character; keep chains short in production configs.

## What This Project Is

Bandstand is a real-time music performance system integrating three components via OSC (Open Sound Control):
- **Sonic Pi** (audio generation) — the primary runtime; all `.rb` files run inside Sonic Pi
- **Open Stage Control** (UI) — sends/receives OSC on port 7777
- **Processing** (visualizations, optional) — receives OSC on port 8000

## Running the System

**Prerequisite**: Set `:ss_path` in `~/.sonic-pi/config/init.rb` with an absolute path (no `~`):
```ruby
set :ss_path, "/Users/username/dev/bandstand/"
```

**Entry point**: Load `bandstand.rb` in Sonic Pi — never `osc_monitor.rb` directly. The wrapper exists to prevent buffer overflow.

**Open Stage Control setup**: osc-port `7777`, load `osc_controller.json`, custom-module `osc_controller.js`, theme `osc_controller_theme.css`, send to `127.0.0.1:4560`.

## Library Load Order

Libraries are loaded in `osc_monitor.rb` in dependency order. This matters — do not reorder:

1. `lib-util.rb` — string/ring utilities, sample-reference helpers (`cfg_sample_path`, `dice_paths_for`), pane pagination constants
2. `lib-io.rb` — JSON I/O (`initJSON`, `load_config`, `write_unique_JSON`); loads `lib-defaults.rb` (`ensure_defaults`) itself
3. `lib-fav.rb` — favorites lists (`add_fav_inst`, `remove_fav_inst`, `prev_fav`, `next_fav`)
4. `lib-sample.rb` — custom samples: warm-up (`warm_sample`, `warm_drum_samples`), dice pool (`refresh_dice_paths`), attribution export
5. `lib-fx.rb` — `fx_chain()` effects processing
6. `lib-state.rb` — config → real-time state (`init_time_state`, `init_drum_component`, tonics and patterns)
7. `lib-osc-animation.rb` — Processing communication via `osc_anim`
8. `lib-play.rb` — core playback engine (drums, bass, chord, solo)
9. `lib-osc.rb` — outbound UI updates (`osc_ctrl`, `init_osc_controls`) and the sample-pack browsing panes
10. `lib-dyn-live_loop.rb` — `runLoop` / `stopLoop` (defined; nothing calls them at present)
11. `lib-chord-gen.rb` — chord generation; loads `lib-modes.rb` (extra scales and chords)
12. `lib-mon.rb` — inbound OSC dispatch (`handle_osc`, `drum_mon`, `fx_mon`)
13. `lib-synths.rb` — custom synths (`load_custom_synths`), called once before the first config is read

`lib-defaults.rb` runs at position 2, so anything `ensure_defaults` calls must be defined in `lib-util.rb`. A later definition happens to work at runtime (the first `initJSON` runs after every `eval_file`), which is what makes the mistake easy to miss.

## Configuration System

Configs are JSON files in `config/`. `_default.json` is the base template. Named configs (e.g., `summer.json`) are complete arrangements. Config structure:
```json
{
  "tempo": 120,
  "solo": { "inst": "piano", "fx": [["reverb", 0.9, 0.5], ["none", ...]], ... },
  "bass": { "synth": "fm", "tonics": [], "pattern": [], "fx": [...], ... },
  "chord": { "type": 1, "synth": "piano", "tonics": [], "pattern": [], ... },
  "drums": { "count": 16, "kick": { "beats": "0000000000000000", ... }, ... }
}
```
- **Effects arrays**: `[["reverb", room_size, mix], ["compressor", [attack, ...], [threshold, ...]]]`
- **Drum beats**: a string of `"0"`/`"1"`, one character per step (`drums.count`, 16 by default)
- **Drum `sample`**: a built-in name (`bd_tek`) or a pack path relative to `:smp_path` (`<pack>/one_shots/<file>.wav`); the `/` tells them apart. `dice: true` plays a random favorite on every active beat
- **`fav` arrays**: curated synth/sample lists shown in UI dropdowns
- **Synth names**: any name in `synth_names`, built-in or custom. `ensure_defaults` swaps a name Sonic Pi does not know for a built-in (`fallback_synth`), keeps the original in `_missing_synth`, and `initJSON`/`load_config` say so via `/NOTIFY` — a config written for the custom synths still plays on a machine without them
- **Keys starting with `_`** (`_path`, `_dice_paths`, `_missing_synth`) are derived on load by `ensure_defaults` and stripped on save by `compact_json` — never keep saved data in one

Startup loads `_default.json` with `cfg = initJSON(config_path + "_default.json")`. The UI's Open goes through `load_config`, which asks `config_problem` first and refuses anything that is not an arrangement, telling the UI why via `/NOTIFY` and leaving the running config untouched — an exception on that path would kill `:osc_monitor` and with it all UI control. Save (`write_unique_JSON`) never overwrites: it writes a numbered copy beside the open file (`summer_01.json`), plus `<name>_attributions.txt` when the arrangement can reach custom samples.

## Real-Time State Pattern

Sonic Pi's global state coordinates live loops and UI updates:
```ruby
set :drums, cfg['drums']    # initialize from config (init_time_state_drums)
rt_drums = get(:drums)      # read inside live loops for real-time changes
```
Key state variables: `:tempo`, `:beat`, `:drums`, `:bass_state`, `:chord_state`, `:bass_rec`, `:chord_rec`, `:ctrl_ip`/`:ctrl_port`, `:anim_ip`/`:anim_port`, plus `:lib_path`, `:smp_path` and `:warmed_samples` (sample buffers already loaded).

The `auto` flag on each instrument section controls whether loops read real-time state (`get(...)`) or use cached values — this is how UI changes take effect without stopping loops.

## Live Loops

`osc_monitor.rb` declares ten fixed live loops. `:the_cue` runs `play_cue`, which emits `cue :tick` once per beat, and must stay declared after every other loop that syncs (the code says so in capitals). The beat loops (`:drum_kick`, `:drum_snare`, `:drum_cymbal`, `:bass`, `:chord`) `sync :tick`; the event loops (`:midi_solo`, `:midi_bass`, `:midi_chord`, `:osc_monitor`) sync on incoming MIDI and OSC. Loops are never stopped or restarted: behavior changes by toggling state flags.

An uncaught exception inside a live loop ends that loop for the rest of the session. In `:osc_monitor` that silently ends all UI control while the music plays on, so its handlers must degrade gracefully rather than raise.

`lib-dyn-live_loop.rb` defines `runLoop(name, fn)` / `stopLoop(name)` for creating loops on the fly; nothing uses them at present.

## OSC Communication

**Outbound to UI** via `osc_ctrl(path, *args)`:
```ruby
osc_ctrl "/current_beat", beat_number
osc_ctrl "/synths", json_string   # populate UI dropdowns
```

**Outbound to Processing** via `osc_anim(path, *args)`:
- `/drum` — `instrument:String, amp:Float, beat_on:Int, on:Int`
- `/key` — `instrument:String, note:Int, amp:Float`

**Inbound from UI**: `live_loop :osc_monitor` (in `osc_monitor.rb`) syncs on `/osc:<ctrl_ip>:<ctrl_port>/**`, handles `/open` itself and passes everything else to `handle_osc` in `lib-mon.rb`, whose handlers update `cfg` and global state via `set`. Open Stage Control applies values Sonic Pi sends with `send: false`, so they are never echoed back.

**Notifications**: `osc_ctrl "/NOTIFY", icon, text` shows a toast in the UI. Icons are Font Awesome 6 Free names (`triangle-exclamation`, `folder-plus`, `dice`); older names such as `alert-circle` are not in the set.

## Custom Sample Packs

Library of Congress [Citizen DJ](https://citizen-dj.labs.loc.gov) packs, listed in `sample_packs.json` at the repo root — not in `config/`, whose every `.json` the Open dialog offers.

- `scripts/fetch_pack.py <pack>` downloads, unpacks into `samples/<pack>/` and indexes; `--list` shows each pack's status. An interrupted download resumes when the same command is run again. Stdlib Python only.
- `samples/` is gitignored. `:smp_path` in `init.rb` can move it (an external drive), and a pack folder may be a symlink.
- `scripts/index_samples.py` writes each pack's `index.json`, grouping `<title>_<id>_<seq>_<hh-mm-ss>.wav` files by source recording, so Sonic Pi never lists a folder of thousands of files at performance time and no pane payload nears UDP's ~64 KB limit. A file that does not match lands in a single `(ungrouped)` item — the sign of a new naming scheme.
- **Warm before state.** `warm_drum_samples` loads buffers and onset data at startup, on Open, on sample select and when `random` is switched on — always before the state the loops read. A cold sample is loaded on another thread and its hit fires late.
- **Dice draws only from a drum's favorites**, because favorites are already warm. Do not widen the pool to unwarmed samples: a loaded excerpt holds several megabytes.
- **Browsing panes paginate.** An Open Stage Control switch has no scrollbar and an 8px row floor, so panes show 24 entries plus page arrows, and the modal's `popupHeight: 400` is load-bearing. See the comments above `pane_page_size` in `lib-util.rb` and `folder_flat?` in `lib-osc.rb` before changing either.
- **Pack folders wear the custom icon.** In the group pane a pack folder's label ends with `custom_icon` (`lib-osc.rb`), the sliders icon the synth lists put after a custom synth. The three `_inst_groups` switches' `css` left-aligns their rows and pushes that icon right by its class, `fa-sliders`, so the Favorites heart and the page arrows stay beside their text: change the css with the icon (`tests/run panes` checks they agree). The recording and sample panes (`_inst_items`, `_inst`) left-align too, but the sample pane stays centred with a spacer after the label: a label too long for its row still clips at both ends, since cut at the right only, a flat folder's long rows would all show the recording title they share.
- **Two panes or three.** A pack folder keeps its middle pane of source recordings only when picking one narrows the list; a small folder, or one whose recordings hold only a few clips each, is browsed flat (`pane_flat_max`, `pane_flat_ratio`). The folder's shape decides, never whether it holds excerpts or one-shots.
- **Packs are content, not code.** Comments, tests and docs never name a pack, a recording or a figure measured on one: state the general rule, and use made-up examples (`my-pack/one_shots/Kick_x.wav`). Naming the format (Citizen DJ) is fine, and `sample_packs.json` lists real packs because that is its job.

## Custom Synths

SuperCollider synths in `synthdefs/` (see its README): `tall_upright`, a modelled piano made for Bandstand, and the rest adapted from SCLOrkSynths. **That folder is GPL-3.0**, unlike the rest of the repo.

- `synthdefs/synths.scd` is the source. Building it (`/Applications/SuperCollider.app/Contents/MacOS/sclang synthdefs/synths.scd`) writes `compiled/bandstand-<name>.scsyndef` and `synths.json`; both are committed, so playing needs no SuperCollider. The build is reproducible. Run `tests/run synths` after it.
- `load_custom_synths` (`lib-synths.rb`) loads `compiled/` with `load_synthdefs` and enters each synth in `synths.json` into Sonic Pi's own registry (`SonicPi::Synths::BaseInfo`) as a `SonicPiSynth`. That puts it in `synth_names` (so in every synth list and favorites list, where `synth_choices` in `lib-osc.rb` puts `custom_icon`, a sliders icon, after its label), BPM-scales its ADSR and parses note names, and `use_synth` still rejects a misspelt name. No playback code knows the difference. It never replaces an entry that is not its own, and any failure logs and registers nothing.
- **One interface for all of them, Sonic Pi's**: `note amp pan attack decay sustain release attack_level decay_level sustain_level env_curve out_bus`, and the same defaults as Sonic Pi's synths. Sonic Pi sends a synth only the opts a call gives, so a default in the SynthDef that differs from the registry's would change the sound silently; `synths.json` carries the compiled defaults into the registry so the two cannot disagree.
- **No look-ahead, no tails, no gates.** `Limiter` and `CompanderD` delay the whole note by 10 ms against the drums; a delay-line voice (`CombN`, a waveguide) sounds one period late unless the dry exciter is added; a built-in reverb is cut off when the envelope frees the synth; a gated envelope never ends, because Sonic Pi never releases a gate. Each synth's `gain` was set against Sonic Pi's own synths at the same notes.
- `tall_upright` lives in `tall_upright.scd`, its settings in a table there: `synths.scd` builds it with them, and `audition.scd` plays it from a MIDI keyboard in the SuperCollider IDE with every setting on a slider. A voice may return two channels (left, right), which the wrapper balances; the 15 mono ones are panned as before.
- `tests/run synths` also checks that every synth writes two channels and that Sonic Pi's engine (SuperSonic) has every UGen it uses: a UGen it lacks fails the synth there though it builds and renders in SuperCollider.
- `osc_monitor.rb` does `require 'json'`. Sonic Pi only has `JSON` as a side effect of loading multi_json, which a headless Sonic Pi did not do.

## Effects Chain

```ruby
with_effects fx_chain(instrument['fx']) do
  # playback code
end
```
`fx_chain` in `lib-fx.rb` converts the nested array format into nested `with_fx` blocks. Effect order matters for latency and sound character.

## Development Workflow

**Live reload a library** (without restarting):
```ruby
eval_file lib_path + 'lib-name.rb'
```

**OSC debugging**: Set `use_osc_logging true` at the top of `osc_monitor.rb`.

**Run the tests** before committing: `tests/run` (all, a few seconds) or `tests/run panes dice` (by name). They load the real libraries outside Sonic Pi behind stand-ins for its API, so they catch logic errors and crashes, never timing or sound. When behavior changes on purpose, change its test in the same commit. A pre-commit hook (`cp tests/pre-commit .git/hooks/pre-commit`, once per clone) runs them on the staged files and refuses a failing commit; never bypass it with `--no-verify` unasked. See [tests/README.md](tests/README.md).

**Test a config change** (opening it from the UI does the same, warming its samples first):
```ruby
cfg = load_config(config_path + "test_config.json")  # nil, with a /NOTIFY, if it is not a config
init_time_state cfg          # the state the live loops read
init_osc_controls cfg, true  # true = also resend the synth, sample-group and fx lists
```

## Conventions

- Functions: `define :snake_case_name`
- Library files: `lib-{category}.rb`
- Config variants: descriptive names with optional suffixes — `(anim)` for animation-enabled, `(final)` for production versions
- OSC paths: `/snake_case` (e.g., `/cfg_path`, `/current_beat`)
- `rhythm = 1.0` is a whole note at the current BPM; all sleep values are multiples of this
- Prefer graceful degradation over exceptions in real-time audio contexts
