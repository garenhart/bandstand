# Bandstand

A real-time music **performance system**. A touch/mouse UI drives a live Sonic Pi audio engine, with optional synchronized visuals — all wired together over OSC (Open Sound Control).

- 🎛️ Live control of instruments, effects, drum patterns, and tempo
- 🔊 Real-time audio generation and playback in Sonic Pi
- 🎹 MIDI input for live solo / bass / chord recording
- 🎚️ Sixteen extra synths (a modelled upright piano, basses, keys, pads, leads, mallets) beside Sonic Pi's own — no extra software needed
- 🌈 Optional music-synced visuals in Processing
- 💾 Save and recall complete arrangements as JSON configs
- 🥁 Library of Congress sample packs for the drums — browse thousands of clips, roll a random favorite on every beat, and save the credits with the arrangement

## How it fits together

```mermaid
flowchart LR
    OSC["🎛️ Open Stage Control<br/>UI · port 7777"]
    SP["🔊 Sonic Pi<br/>Audio · port 4560"]
    PR["🌈 Processing<br/>Visuals · port 8000<br/><i>(optional)</i>"]
    OSC -- "OSC control" --> SP
    SP -- "OSC feedback" --> OSC
    SP -- "OSC drum / key" --> PR
```

| Component | Role | Listens on | Sends to |
|-----------|------|-----------|----------|
| **Open Stage Control** | User interface | `7777` | Sonic Pi `4560` |
| **Sonic Pi** | Audio engine (the runtime) | `4560` | UI `7777`, Processing `8000` |
| **Processing** *(optional)* | Visualizations | `8000` | — |

> Run every component on the **same machine** (`127.0.0.1`) for minimal latency.

## 1. Prerequisites

| Software | Min version | Download |
|----------|-------------|----------|
| **Sonic Pi** | 3.3.0 | <https://sonic-pi.net/> |
| **Open Stage Control** | 1.27 | <https://openstagecontrol.ammd.net/> |
| **Processing** *(optional)* | 4.0 | <https://processing.org/> |
| **Python 3** *(optional, for sample packs)* | 3.8 | <https://www.python.org/> — macOS ships one with the Xcode Command Line Tools |

If you use Processing, also install the `oscP5` and `controlP5` libraries via
**Sketch → Import Library → Manage Libraries…**

## 2. Get the code

```bash
git clone https://github.com/garenhart/bandstand
git clone https://github.com/garenhart/bandstand-visualizer   # optional, for visuals
```

```
bandstand/
├── bandstand.rb           # ← load THIS in Sonic Pi (wrapper, prevents buffer overflow)
├── osc_monitor.rb           # main engine (loaded by the wrapper)
├── osc_controller.json      # Open Stage Control layout
├── osc_controller.js        # Open Stage Control custom module
├── osc_controller_theme.css # Open Stage Control theme
├── sample_packs.json        # the sample packs you can fetch (see step 5)
├── synthdefs/               # the extra synths, ready to play (see synthdefs/README.md)
├── config/                  # arrangements (_default.json is loaded on start)
├── lib/                     # Sonic Pi libraries
├── scripts/                 # fetch_pack.py, index_samples.py and session-file tools
├── tests/                   # tests/run checks the libraries and scripts (see tests/README.md)
└── samples/                 # downloaded sample packs (created on first fetch, not in git)
```

## 3. Configure

### a. Point Sonic Pi at the project (required)

Edit Sonic Pi's init file — create it if missing:

| OS | Path |
|----|------|
| macOS / Linux | `~/.sonic-pi/config/init.rb` |
| Windows | `%USERPROFILE%\.sonic-pi\config\init.rb` |

Add one line with the **absolute** path to your clone (note the trailing slash):

```ruby
set :ss_path, "/Users/username/dev/bandstand/"
```

> ✅ `/Users/username/dev/bandstand/`  &nbsp;&nbsp; ❌ `~/dev/bandstand/` — `~` is not expanded.

Save and **restart Sonic Pi**.

### b. Configure Open Stage Control (required)

Launch Open Stage Control and fill in these fields (paths point into your clone):

| Field | Value |
|-------|-------|
| **send** | `127.0.0.1:4560` |
| **osc-port** | `7777` |
| **load** | `…/bandstand/osc_controller.json` |
| **custom-module** | `…/bandstand/osc_controller.js` |
| **theme** | `…/bandstand/osc_controller_theme.css` |

<img src="readme/open-stage-control-interface.png" alt="Open Stage Control settings: send=127.0.0.1:4560, osc-port=7777, load/custom-module/theme pointing at the bandstand folder" width="640">

### c. Configure Processing (optional)

Open a sketch from `bandstand-visualizer` (e.g. `keyboard_and_drums/keyboard_and_drums.pde`).
It listens on port `8000` by default — change `new OscP5(this, 8000)` only if you also change
`:anim_port` in `osc_monitor.rb`.

## 4. Run

Start the components **in this order**:

1. **Open Stage Control** — press ▶ (top-left). The launcher prints `Server started…` and a client window opens.
2. **Processing** *(optional)* — open a visualizer sketch and click **Run**.
3. **Sonic Pi** — open `bandstand.rb`, press **Run**.

On Run, Sonic Pi loads `config/_default.json`, populates the UI dropdowns, and starts the live
loops. Adjust anything in the Open Stage Control UI and you'll hear it change in real time.

> Open a saved arrangement with the file button in the UI — it shows the current arrangement's name. **Save** never overwrites: it writes a numbered copy beside the open file (`summer_01.json`).

## 5. Add sample packs (optional)

Besides Sonic Pi's built-in samples, the drums can play Library of Congress
[Citizen DJ](https://citizen-dj.labs.loc.gov) sample packs. Each is hundreds of
megabytes, so they are downloaded rather than kept in the repo:

```bash
scripts/fetch_pack.py --list          # every pack: its id, size, rights and status
scripts/fetch_pack.py <pack>          # download, unpack and index one, by id
```

If a download is interrupted, run the same command again: it picks up where it
stopped. Then run `bandstand.rb` again and the new pack appears in the sample
picker. A pack that is **re-indexed** while Bandstand is running needs a Sonic Pi
restart: each pack's index is read once per session.

In each drum's sample picker the installed packs follow Sonic Pi's own groups,
each folder marked with a sliders icon: choose a pack folder, then a clip. A folder whose recordings each hold many
clips adds a step between them: pick the recording first. The **dice**
button plays a random favorite on every active beat.

Packs go in `samples/`, which git ignores. To keep them elsewhere — an external
drive, say — add `set :smp_path, "/absolute/path/"` to `init.rb`, or make
`samples/<pack>` a symlink.

**Rights.** `--list` shows each pack's rights. Some are public domain; the rest
are marked `unverified`, so read the collection's page before publishing
anything made with them. When you save an arrangement that uses pack samples,
Bandstand writes `<name>_attributions.txt` beside it with each recording's
credit.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `undefined ... ss_path` / nothing loads | `:ss_path` missing or has `~`. Use a full absolute path with trailing `/`, then restart Sonic Pi. |
| UI shows but no sound / no response | Check **send** = `127.0.0.1:4560` and **osc-port** = `7777`. Confirm Open Stage Control is running *before* you press Run in Sonic Pi. |
| Empty / blank dropdowns | Re-run `bandstand.rb` (init runs twice on purpose to fill them). |
| No visuals | Verify `oscP5` + `controlP5` are installed and the sketch's port matches `:anim_port` (8000). |
| Port already in use | Make sure nothing else holds `7777` or `8000`. |
| Loaded `osc_monitor.rb` directly and it errored | Always load **`bandstand.rb`** — the wrapper avoids a buffer overflow. |
| Warning: *"… is not a config"* | You opened a JSON file that isn't an arrangement. Nothing changed and the current one keeps playing; pick a file from `config/`. |
| Warning: *"… no bass synth called …, playing fm"* | The arrangement names a synth this Sonic Pi does not have, so a built-in one plays instead. If it is one of the extra synths, check the Sonic Pi log for a `custom synths` line saying why they did not load. |
| A fetched pack is missing from the sample picker | Check `scripts/fetch_pack.py --list` shows the pack as `installed, indexed`, then run `bandstand.rb` again. |
| A pack shows a single `(ungrouped)` row | The indexer did not recognise the pack's file names. Update your clone, run `scripts/index_samples.py <pack>`, then restart Sonic Pi. |

## License

MIT, except [`synthdefs/`](synthdefs/), which is GPL-3.0: most of its synths are adapted from
[SCLOrkSynths](https://github.com/SCLOrkHub/SCLOrkSynths).
