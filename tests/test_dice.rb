# Dice: every active beat plays a random favourite. The pool is resolved and
# warmed off the audio thread and guaranteed non-empty, so play_drum can roll
# with one hash read, one rand_i and one index. These tests run the REAL
# play_drum, with Sonic Pi's timing stubbed out, rather than reading the branch.
require_relative "helper"

# --- enough of Sonic Pi for play_drum to run -------------------------------
def use_real_time; end
def use_bpm(*); end
def sync(*); end
def sleep(*); end
def rhythm; 1.0; end
def density(*); yield; end
def with_effects(*); yield; end
def fx_chain(fx); fx; end
def animate_drum_at(*); end
def pick(*args); lambda { |col| col.pick(1, *args) }; end
$forced = [] # rand_i returns these, in order, then 0
def rand_i(max = 2); max.zero? ? 0 : ($forced.shift || 0) % max; end
$played = []
def sample(path, **opts); $played << [path, opts]; end
eval_file ROOT + "lib/lib-play.rb"

def drum_node(over = {})
  { 'sample' => 'bd_tek', 'amp' => 0.8, 'pitch_shift' => 0, 'random' => false,
    'reverse' => false, 'range' => [0.0, 1.0], 'fav' => [], 'on' => true,
    'animate' => false, 'beats' => '1' * 16 }.merge(over)
end
def drums_cfg(kick = {})
  d = { 'count' => 16, 'auto' => true, 'tempo_factor' => 1 }
  %w[kick snare cymbal].each { |x| d[x] = drum_node(x == 'kick' ? kick : {}) }
  { 'drums' => d, 'tempo' => 120, 'solo' => {}, 'bass' => {}, 'chord' => {} }
end
# Load a kick through ensure_defaults, as a config is loaded, and play one bar.
def play_bar(kick)
  cfg = ensure_defaults(drums_cfg(kick))
  set :drums, cfg['drums']; set :tempo, 120
  $played = []
  play_drum 'kick', cfg
  $played
end

section "the pool is resolved and never empty" do
  check("built-in favourites resolve to symbols", dice_paths_for(drum_node('fav' => %w[bd_haus bd_fat])), %i[bd_haus bd_fat])
  mixed = dice_paths_for(drum_node('fav' => ['my-pack/one_shots/a.wav', 'bd_haus']))
  check("pack favourites resolve to absolute paths", mixed[0], get(:smp_path) + 'my-pack/one_shots/a.wav')
  check("built-ins in a mixed pool stay symbols", mixed[1], :bd_haus)
  check("no favourites: falls back to the current sample", dice_paths_for(drum_node('fav' => [])), [:bd_tek])
  check("a nil favourites list: same fallback", dice_paths_for(drum_node('fav' => nil)), [:bd_tek])
  check("blank entries are dropped", dice_paths_for(drum_node('fav' => ['', 'bd_haus'])), [:bd_haus])
  check("only blanks: still falls back", dice_paths_for(drum_node('fav' => ['', ''])), [:bd_tek])
end

section "loading and saving" do
  cfg = ensure_defaults(drums_cfg('fav' => ['bd_haus']))
  check("dice defaults to off", cfg['drums']['kick']['dice'], false)
  check("the pool is derived at load", cfg['drums']['kick']['_dice_paths'], [:bd_haus])
  check("solo, bass and chord get no dice -- they have no sample",
        %w[solo bass chord].map { |s| cfg[s].key?('dice') }, [false, false, false])
  check("a saved dice: true survives loading", ensure_defaults(drums_cfg('dice' => true))['drums']['kick']['dice'], true)
  saved = JSON.parse(compact_json(cfg))['drums']['kick']
  check("dice and favourites are saved", [saved['dice'], saved['fav']], [false, ['bd_haus']])
  check("the derived _dice_paths and _path are not", [saved.key?('_dice_paths'), saved.key?('_path')], [false, false])
end

section "the UI keeps the pool current" do
  cfg = ensure_defaults(drums_cfg('fav' => ['bd_haus']))
  reset_osc
  drum_mon(['', 'kick_dice'], 'kick', [1.0], cfg)
  check("turning dice on sets it", cfg['drums']['kick']['dice'], true)
  check("and reaches the state the loop reads", get(:drums)['kick']['dice'], true)
  check("no warning while there are favourites", sent("/NOTIFY"), nil)
  drum_mon(['', 'kick_fav'], 'kick', [1.0], cfg) # favourite the current sample
  check("favouriting a sample grows the pool", get(:drums)['kick']['_dice_paths'].include?(:bd_tek), true)
  init_drum_component cfg, 'kick', 'sample', 'sn_dub'
  check("a sample change re-derives the pool too", cfg['drums']['kick']['_dice_paths'].empty?, false)
  bare = ensure_defaults(drums_cfg('fav' => []))
  reset_osc
  drum_mon(['', 'kick_dice'], 'kick', [1.0], bare)
  check("dice on with no favourites says it has nothing to vary", sent("/NOTIFY"), "dice")
end

section "play_drum rolls on every active beat" do
  off = play_bar('dice' => false, 'fav' => %w[bd_haus bd_fat])
  check("dice off: the fixed sample on all 16 beats", [off.length, off.map(&:first).uniq], [16, [:bd_tek]])
  $forced = (0...16).map { |i| i % 3 }
  on = play_bar('dice' => true, 'fav' => %w[bd_haus bd_fat bd_boom]).map(&:first)
  check("dice on: still 16 beats", on.length, 16)
  check("dice on: every beat drawn from the pool", (on.uniq - %i[bd_haus bd_fat bd_boom]), [])
  check("dice on: follows rand_i exactly", on.first(3), %i[bd_haus bd_fat bd_boom])
  check("dice on: the fixed sample is never played", on.include?(:bd_tek), false)
  $forced = []
  lone = play_bar('dice' => true, 'fav' => []).map(&:first)
  check("dice on, no favourites: the current sample, no beat dropped", [lone.length, lone.uniq], [16, [:bd_tek]])
  $forced = [1] * 16
  ranged = play_bar('dice' => true, 'fav' => %w[bd_haus bd_fat], 'range' => [0.1, 0.9])
  check("rolled beats keep the range settings", [ranged.first[1][:start], ranged.first[1][:finish]], [0.1, 0.9])
  $forced = [1] * 16
  rnd = play_bar('dice' => true, 'fav' => %w[bd_haus bd_fat], 'random' => true)
  check("dice and a random onset work together", rnd.first[1][:onset].class, Proc)
  sparse = play_bar('dice' => true, 'fav' => %w[bd_haus], 'beats' => '1000' * 4)
  check("silent beats stay silent while dice is on", sparse.length, 4)
  muted = play_bar('dice' => true, 'fav' => %w[bd_haus], 'on' => false)
  check("a muted drum stays silent while dice is on", muted.length, 0)
end

finish
