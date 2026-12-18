# Opening configs: config_problem / load_config, and the real Open branch of
# osc_monitor.rb. An exception on the Open path would kill :osc_monitor and with
# it all UI control for the session, so every bad input must come back as nil
# plus a /NOTIFY -- never as a raise.
require_relative "helper"

def write_tmp(name, body); path = File.join(TMP, name); File.write(path, body); path; end
def default_cfg; JSON.parse(File.read(ROOT + "config/_default.json")); end
def without(*path); d = default_cfg; *head, last = path; head.reduce(d) { |h, k| h[k] }.delete(last); d; end
def last_notify; sent_all("/NOTIFY"); end
CONFIGS = Dir[ROOT + "config/*.json"].sort

section "every config in config/ is accepted, and loads exactly as initJSON does" do
  CONFIGS.each do |f|
    name = File.basename(f)
    check("#{name}: no problem found", config_problem(JSON.parse(File.read(f))), nil)
    reset_osc
    check("#{name}: load_config == initJSON, no notice", [load_config(f) == initJSON(f), last_notify], [true, nil])
  end
end

section "JSON files the Open dialog can reach that are not configs are refused" do
  others = [ROOT + "sample_packs.json", ROOT + "osc_controller.json"]
  others += indexed_packs.first(1).map { |p| get(:smp_path) + p + "/index.json" }
  others.each do |f|
    check("#{f.sub(ROOT, '').sub(get(:smp_path), 'samples/')} is refused",
          config_problem(JSON.parse(File.read(f))).nil?, false)
  end
end

section "shapes that are not a config" do
  check("an array", config_problem([1, 2]), "not a JSON object")
  check("a string", config_problem("x"), "not a JSON object")
  check("null", config_problem(nil), "not a JSON object")
  check("an empty object", config_problem({}), "no solo, bass, chord, drums section")
  check("one missing section", config_problem(without("solo")), "no solo section")
  check("a section of the wrong type", config_problem(default_cfg.merge('bass' => [])), "no bass section")
end

section "right skeleton, junk where the live loops read every beat" do
  check("no tempo", config_problem(without("tempo")), "no tempo")
  check("tempo as a string", config_problem(default_cfg.merge('tempo' => "120")), "no tempo")
  check("no drum count", config_problem(without("drums", "count")), "no drum count")
  check("no tempo_factor", config_problem(without("drums", "tempo_factor")), "no drum tempo_factor")
  check("no snare", config_problem(without("drums", "snare")), "no snare drum")
  check("kick without sample", config_problem(without("drums", "kick", "sample")), "kick has no sample")
  check("cymbal without beats", config_problem(without("drums", "cymbal", "beats")), "cymbal has no beats")
  d = default_cfg; d['drums']['kick']['range'] = [0.0]
  check("a one-ended range", config_problem(d), "kick has no range")
  check("bass without tonics", config_problem(without("bass", "tonics")), "bass has no tonics")
  check("chord without pattern", config_problem(without("chord", "pattern")), "chord has no pattern")
  skel = { 'solo' => {}, 'bass' => {}, 'chord' => {}, 'drums' => { 'kick' => {}, 'snare' => {}, 'cymbal' => {} } }
  check("the bare skeleton is still refused", config_problem(skel).nil?, false)
end

section "load_config never raises, and tells the UI why" do
  cases = {
    "a missing file"    => [File.join(TMP, "nope.json"), "could not be read (Errno::ENOENT)"],
    "a directory"       => [TMP, "could not be read (Errno::EISDIR)"],
    "malformed JSON"    => [write_tmp("broken.json", '{"tempo": 120,'), "not valid JSON"],
    "an empty file"     => [write_tmp("empty.json", ""), "not valid JSON"],
    "a non-config"      => [write_tmp("packs.json", File.read(ROOT + "sample_packs.json")), "no solo, bass, chord, drums section"],
  }
  cases.each do |what, (path, reason)|
    reset_osc
    got = begin; load_config(path); rescue Exception => e; "RAISED #{e.class}"; end
    check("#{what}: returns nil", got, nil)
    check("#{what}: notice names the file and the reason",
          last_notify, ["triangle-exclamation", "#{File.basename(path)} is not a config: #{reason}"])
  end
end

# Last: this section replaces warm_drum_samples, init_time_state and
# init_osc_controls with recorders for the rest of the file.
section "the real Open branch, sliced out of osc_monitor.rb" do
  src = File.read(ROOT + "osc_monitor.rb")
  start = src.index('  if token[1] == "open"')
  stop = src.index("\n  else\n", start)
  check("the Open branch is where this test expects it", [start.nil?, stop.nil?], [false, false])
  branch = src[start...stop] + "\n  end\n"
  $calls = []
  Object.send(:define_method, :warm_drum_samples) { |c| $calls << [:warm, c] }
  Object.send(:define_method, :init_time_state) { |c| $calls << [:time, c] }
  Object.send(:define_method, :init_osc_controls) { |c, *a| $calls << [:ui, c] }

  run_open = lambda do |path, running_cfg, running_file|
    b = Object.new.instance_eval { binding }
    { token: [nil, "open"], n: [path], cfg: running_cfg, cfgFile: running_file,
      bass_rec: true, chord_rec: true }.each { |k, v| b.local_variable_set(k, v) }
    $calls = []; reset_osc
    set :bass_rec, true; set :chord_rec, true
    eval(branch, b)
    [b.local_variable_get(:cfg), b.local_variable_get(:cfgFile)]
  end

  running_file = ROOT + "config/_default.json"
  running = initJSON(running_file)
  c, f = run_open.(write_tmp("packs.json", File.read(ROOT + "sample_packs.json")), running, running_file)
  check("refused: the running config object is kept", c.equal?(running), true)
  check("refused: Save still names the loaded file", f, running_file)
  check("refused: nothing is warmed or re-initialised", $calls, [])
  check("refused: record flags untouched", [get(:bass_rec), get(:chord_rec)], [true, true])
  check("refused: the Open widget gets its label back", sent("/open"), running_file)
  check("refused: the UI is told why", last_notify.nil?, false)

  target = CONFIGS.find { |x| !x.end_with?("_default.json") }
  c, f = run_open.(target, running, running_file)
  check("accepted: cfg is the new arrangement", c.equal?(running), false)
  check("accepted: Save names the opened file", f, target)
  check("accepted: warmed, then time state, then UI twice", $calls.map(&:first), [:warm, :time, :ui, :ui])
  check("accepted: every step got the new config", $calls.all? { |_, x| x.equal?(c) }, true)
  check("accepted: record flags reset", [get(:bass_rec), get(:chord_rec)], [false, false])
  check("accepted: no warning, label left alone", [last_notify, sent("/open")], [nil, nil])
end

finish
