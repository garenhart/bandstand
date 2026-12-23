# Custom synths (synthdefs/): that what synths.scd built agrees with what
# synths.json says, that lib-synths enters each in Sonic Pi's real synth
# registry exactly as Sonic Pi's own are entered, and that a config naming a
# synth this Sonic Pi lacks still loads. The sound itself cannot be checked
# here: synths.scd's comments record how each was measured.
require_relative "helper"

SYNTH_DIR = ROOT + "synthdefs/"
MANIFEST = JSON.parse(File.read(SYNTH_DIR + "synths.json"))["synths"]
NAMES = MANIFEST.map { |s| s["name"] }
BUILTIN_SYNTHS = SonicPi::Synths::BaseInfo.all_synths.dup # before any registering

# Sonic Pi's standard synth opts, which every custom synth takes, and out_bus,
# which Sonic Pi adds to every trigger to route the synth through FX.
STANDARD = %w[note amp pan attack decay sustain release
              attack_level decay_level sustain_level env_curve]

# A compiled SynthDef file (SuperCollider's SynthDef2 format, big-endian), read
# as far as its UGens: [the SynthDef's name, {control => default},
# [[UGen class, number of inputs]...]].
def read_synthdef(path)
  d = File.binread(path)
  pos = 0
  take = lambda { |n| s = d.byteslice(pos, n); pos += n; s }
  int = lambda { take.(4).unpack1("N") }
  pstring = lambda { take.(take.(1).unpack1("C")) }
  return nil unless take.(4) == "SCgf" && int.() == 2
  take.(2)                                  # number of SynthDefs in the file
  name = pstring.()
  take.(4 * int.())                         # constants
  values = take.(4 * int.()).unpack("g*")   # every control's default
  controls = Array.new(int.()) { [pstring.(), values[int.()]] }.to_h
  ugens = Array.new(int.()) do
    ugen = pstring.()
    take.(1)                                # rate
    inputs, outputs = int.(), int.()
    take.(2 + 8 * inputs + outputs)         # special index, inputs, output rates
    [ugen, inputs]
  end
  [name, controls, ugens]
end

# Sonic Pi 5's audio engine, SuperSonic, is one binary with every UGen built in.
ENGINE = File.join(SONIC_PI_APP, "Contents/Resources/app/server/native/Sonic Pi - SuperSonic")

def info(name); SonicPi::Synths::BaseInfo.get_info(name); end

section "synths.scd built exactly what synths.json lists" do
  compiled = Dir[SYNTH_DIR + "compiled/*.scsyndef"].map { |f| File.basename(f) }.sort
  check("each synth is listed once", NAMES.uniq.length == NAMES.length, true)
  check("every listed synth has its compiled file",
        NAMES.reject { |n| compiled.include?("bandstand-#{n}.scsyndef") }, [])
  check("no compiled file is left from a synth no longer listed",
        compiled - NAMES.map { |n| "bandstand-#{n}.scsyndef" }, [])
  check("every synth names a title, a credit, its source and a description",
        MANIFEST.reject { |s| %w[title credit source doc].all? { |k| s[k].to_s.strip != "" } }.map { |s| s["name"] }, [])
  MANIFEST.each do |s|
    def_name, controls, = read_synthdef(SYNTH_DIR + "compiled/bandstand-#{s['name']}.scsyndef")
    check("#{s['name']}: the file holds SynthDef bandstand-#{s['name']}", def_name, "bandstand-#{s['name']}")
    check("#{s['name']}: it takes exactly Sonic Pi's standard opts and out_bus",
          (controls || {}).keys.sort, (STANDARD + ["out_bus"]).sort)
    check("#{s['name']}: synths.json gives the file's own defaults",
          (controls || {}).reject { |k, _| k == "out_bus" }, s["args"])
  end
end

section "every synth will run in Sonic Pi's audio engine" do
  defs = MANIFEST.map { |s| [s["name"], read_synthdef(SYNTH_DIR + "compiled/bandstand-#{s['name']}.scsyndef")] }
  # Sonic Pi's FX and mixer are stereo: a mono synth is panned, a stereo one
  # balanced, and either writes two channels to out_bus.
  defs.each do |n, (_, _, ugens)|
    check("#{n}: writes two channels to out_bus", ugens.select { |u, _| u == "Out" }.map { |_, i| i - 1 }, [2])
  end
  # A UGen the engine lacks fails the whole synth there, though it builds and
  # renders in SuperCollider: each UGen's name must be one of the engine's own.
  if File.file?(ENGINE)
    engine = File.binread(ENGINE)
    used = defs.flat_map { |_, (_, _, ugens)| ugens.map(&:first) }.uniq.sort
    check("its engine has every UGen the #{used.length} kinds used",
          used.reject { |u| engine.include?("\0#{u}\0") }, [])
    check("and a name it lacks would be caught", engine.include?("\0NoSuchUGen\0"), false)
  else
    skip "UGens against the engine: no SuperSonic in #{SONIC_PI_APP} (Sonic Pi before 5)"
  end
end

section "no custom synth shares a name with one of Sonic Pi's" do
  # A clash is skipped at startup, so Sonic Pi's synth would quietly play in
  # its place. This fails first, after a Sonic Pi update: rename ours.
  check("Sonic Pi's own synths were found (#{BUILTIN_SYNTHS.length})", BUILTIN_SYNTHS.include?(:beep), true)
  check("none of #{NAMES.length} custom names is taken", NAMES.map(&:to_sym) & BUILTIN_SYNTHS, [])
end

section "lib-synths enters them in Sonic Pi's own synth registry" do
  registered = load_custom_synths(SYNTH_DIR)
  check("load_custom_synths registers every listed synth", registered.sort, NAMES.sort)
  check("it sends the compiled folder to the audio server", $synthdef_loads.last, File.join(SYNTH_DIR, "compiled"))
  check("synth_names, which fills every synth dropdown, lists them all",
        NAMES.map(&:to_sym) - synth_names.to_a, [])
  check("Sonic Pi's own synths are all still listed", BUILTIN_SYNTHS - synth_names.to_a, [])
  check("init_osc_synths sends them to the tablet",
        (reset_osc; init_osc_synths; NAMES.reject { |n| sent("/synths").to_s.include?("\"#{n}\"") }), [])

  beep = info(:beep)
  beep_scaled = beep.bpm_scale_args.reject { |a| a.to_s.end_with?("slide") }.sort
  NAMES.each do |n|
    i = info(n)
    next check("#{n} is in the registry", i, :an_entry) unless i
    check("#{n}: plays SynthDef bandstand-#{n}", i.scsynth_name, "bandstand-#{n}")
    check("#{n}: its ADSR is scaled to the BPM, as :beep's is", i.bpm_scale_args.sort, beep_scaled)
    check("#{n}: note takes note names, as :beep's does", i.midi_args, beep.midi_args)
    check("#{n}: decay_level follows sustain_level unless given",
          i.arg_defaults[:decay_level], :sustain_level)
    check("#{n}: its opts are Sonic Pi's standard set",
          i.arg_defaults.keys.map(&:to_s).sort, STANDARD.sort)
  end

  count = synth_names.to_a.length
  load_custom_synths(SYNTH_DIR)
  check("registering again (Bandstand run twice) adds nothing", synth_names.to_a.length, count)
end

section "the synth lists mark each custom synth with an icon" do
  # Open Stage Control draws "^name" in a label as that icon. The value, which
  # is what the tablet sends back when a synth is picked, stays the bare name.
  icon = "^#{custom_synth_icon} "
  label = lambda { |n| split_and_capitalize(n, "_") }
  pairs = (reset_osc; init_osc_synths; parse_pairs(sent("/synths")))
  check("the /synths list is valid JSON, one entry per synth", pairs.length, synth_names.to_a.length)
  check("its values are synth_names, in order", pairs.map(&:last), synth_names.to_a.map(&:to_s))
  check("exactly the custom synths' labels start with the icon",
        pairs.select { |l, _| l.start_with?(icon) }.map(&:last).sort, NAMES.sort)
  check("after the icon, a custom label reads as a built-in's would",
        NAMES.reject { |n| pairs.to_h.key(n) == icon + label.(n) }, [])
  check("Sonic Pi's own keep their plain labels",
        %w[beep piano fm].map { |n| pairs.to_h.key(n) }, %w[beep piano fm].map(&label))

  cfg = initJSON(ROOT + "config/_default.json")
  cfg["bass"]["fav"] = ["fm", NAMES.first]
  favs = (reset_osc; init_osc_synths_fav_inst(cfg, "bass"); parse_pairs(sent("/synths_fav_bass")))
  check("a favourites list marks its custom synths too",
        favs, [[label.("fm"), "fm"], [icon + label.(NAMES.first), NAMES.first]])

  check("custom_synth? takes a name as a string or a symbol",
        [custom_synth?(NAMES.first), custom_synth?(NAMES.first.to_sym)], [true, true])
  check("custom_synth? is false for Sonic Pi's own and for an unknown name",
        [custom_synth?(:beep), custom_synth?("zz_no_such_synth")], [false, false])
end

section "a clash never replaces Sonic Pi's synth" do
  clash = MANIFEST.first.merge("name" => "beep")
  check("a custom synth named beep is skipped", register_custom_synths([clash]), [])
  check(":beep still plays Sonic Pi's", info(:beep).scsynth_name, "sonic-pi-beep")
end

section "load_custom_synths degrades instead of raising" do
  fake = MANIFEST.first.merge("name" => "zz_never_loaded")
  dir = File.join(TMP, "synths-ok/")
  FileUtils.mkdir_p(dir + "compiled")
  File.write(dir + "synths.json", JSON.generate("synths" => [fake]))

  check("no synthdefs folder: nothing registered", load_custom_synths(File.join(TMP, "nowhere/")), [])
  bad = File.join(TMP, "synths-bad/")
  FileUtils.mkdir_p(bad + "compiled")
  File.write(bad + "synths.json", "{ not json")
  check("a broken synths.json: nothing registered", load_custom_synths(bad), [])

  $synthdef_failure = "the audio server is rebooting"
  check("the audio server refusing the load: nothing registered", load_custom_synths(dir), [])
  $synthdef_failure = nil
  check("so no synth is listed that the server does not have", known_synth?("zz_never_loaded"), false)
  check("the same folder registers once the load succeeds", load_custom_synths(dir), ["zz_never_loaded"])
  SonicPi::Synths::BaseInfo.get_all.delete(:zz_never_loaded)
end

section "a config naming a synth this Sonic Pi lacks still loads" do
  default = JSON.parse(File.read(ROOT + "config/_default.json"))
  missing = JSON.parse(JSON.generate(default))
  missing["bass"]["synth"] = "no_such_synth"
  missing["chord"]["synth"] = NAMES.first
  path = File.join(TMP, "missing_synth.json")
  File.write(path, JSON.generate(missing))

  reset_osc
  cfg = load_config(path)
  check("Open loads it", cfg.is_a?(Hash), true)
  check("its bass plays the default config's bass synth instead", cfg["bass"]["synth"], default["bass"]["synth"])
  check("the tablet is told which synth was missing", sent_all("/NOTIFY").to_a.join(" ").include?("no_such_synth"), true)
  check("a custom synth it names is kept", cfg["chord"]["synth"], NAMES.first)
  check("Save writes the swap, never the note of it", compact_json(cfg).include?("_missing_synth"), false)

  reset_osc
  cfg = initJSON(path)
  check("the startup load swaps it the same way", cfg["bass"]["synth"], default["bass"]["synth"])
  check("and says so", sent_count("/NOTIFY"), 1)

  reset_osc
  cfg = load_config(ROOT + "config/_default.json")
  check("a config whose synths all exist is left alone",
        [cfg["solo"]["inst"], cfg["bass"]["synth"], cfg["chord"]["synth"]],
        [default["solo"]["inst"], default["bass"]["synth"], default["chord"]["synth"]])
  check("and raises no notification", sent_count("/NOTIFY"), 0)
end

finish
