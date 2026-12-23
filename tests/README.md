# Tests

```bash
tests/run              # everything, one summary line per file
tests/run panes dice   # just test_panes.* and test_dice.*
tests/run -v           # full output
```

Exits non-zero if anything fails. Runs in a few seconds with the macOS system
`ruby` (2.6) and `python3` (3.8+); nothing to install.

## Before every commit

```bash
cp tests/pre-commit .git/hooks/pre-commit   # once per clone
```

The hook runs the tests on exactly what is being committed (the staged files,
not the working folder) and refuses the commit if any fail, from the terminal
or VS Code's Commit button alike. Git does not carry hooks, so a fresh clone
needs that line again, and so does any change to `tests/pre-commit`.
`git commit --no-verify` skips it once, deliberately.

## What they do — and don't

The Ruby tests load the real `lib/*.rb` outside Sonic Pi. [`helper.rb`](helper.rb)
stands in for the parts of Sonic Pi's API the code reaches (`define`,
`get`/`set`, the sample listings, `osc_send`, `load_synthdefs`) and captures
what would be sent to the UI. Sonic Pi's synth registry is the real one, loaded
from the app, so `synth_names` is what Sonic Pi itself would list. So they catch logic errors and crashes in the real code. They cannot
catch timing or sound problems, or how the UI renders: those still need Sonic Pi
and the tablet.

| File | Covers |
|------|--------|
| `test_config.rb` | Every config in `config/` loads; anything else given to Open is refused with a `/NOTIFY` instead of raising; the real Open branch of `osc_monitor.rb` changes nothing when it refuses |
| `test_panes.rb` | Pagination loses nothing; labels survive the trip to the UI; the flat-or-three-panes rule; Favorites first in the group pane, pack folders marked with the custom icon; how pack indexes are cached; the session and theme css the panes and instrument popups rely on |
| `test_packs.rb` | Every installed pack: grouping, files, credit files, pane rule, attribution export, and that no page sent to the UI nears a UDP datagram |
| `test_dice.rb` | The dice pool is resolved and never empty, saved and loaded correctly, kept current by the UI, and the real `play_drum` rolls on every active beat |
| `test_synths.rb` | The custom synths: manifest and compiled files agree, each writes stereo using only UGens Sonic Pi's engine has, no name clashes with a built-in, each registers as an ordinary Sonic Pi synth (dropdowns, BPM scaling, defaults) without displacing one, any failure registers nothing, and a config naming a synth that is not there plays a built-in and says so |
| `test_names.rb` | No function is defined twice, and none uses a name Sonic Pi already has |
| `test_index.py` | The indexer's file-name rule across every pack's id format, the shared-prefix strip, and every installed pack's `index.json` against its files |
| `test_fetch.py` | Every way a download can stop, then a resume that reproduces the file byte for byte (offline: a fake server stands in for S3) |

Sample packs are not in git, so pack checks run over whatever is installed and
are skipped when nothing is.

## Requirements and overrides

- Sonic Pi installed — its samples and Ruby sources are read. Set
  `SONIC_PI_APP=/path/to/Sonic Pi.app` if it is not in `/Applications`.
- `BANDSTAND_SAMPLES=/path/` if packs live outside `samples/` (as `:smp_path`
  allows).

## Writing one

```ruby
require_relative "helper"

section "what this proves" do
  check("a readable claim", actual, expected)
end

finish
```

- **Test rules, not counts.** "Every recording has its credit file" holds for the
  next pack too; "this pack has 191 recordings" breaks when anything changes.
- **When behaviour is changed on purpose, change its test in the same commit.**
  A test that pins a bug as the expected result is worse than none.
- The libraries are evaluated in a scope of their own, so locals in a test
  cannot be overwritten by library code that assigns the same name.
- Sonic Pi's rings are not Arrays — the helper's `FakeRing` refuses `<<`,
  `reject` and the rest just as Sonic Pi does. Keep it that way.
