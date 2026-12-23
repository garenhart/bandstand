#######################
# lib-synths.rb
# custom synths: the SuperCollider designs in synthdefs/, played like Sonic
# Pi's own
#######################

# Loads the custom synths and lists them beside Sonic Pi's own. Called once at
# startup, before the first config is read, so a config naming one finds it.
#
# synthdefs/synths.scd builds compiled/ and synths.json, which lists what it
# built. load_synthdefs puts the compiled designs into the audio server, and
# Sonic Pi reloads them by itself if the server restarts. Each listed synth is
# then entered in Sonic Pi's synth registry -- the table synth_names, use_synth
# and play all consult -- as a SonicPiSynth taking Sonic Pi's standard opts.
# That is what makes it an ordinary synth rather than an "external" one: it is
# in synth_names, so in every synth dropdown; its attack, decay, sustain and
# release are scaled to the BPM; note accepts names like :e2; and use_synth
# still rejects a misspelt name. No playback code changed: the live loops reach
# these synths through the same use_synth and synth calls as :piano.
#
# Returns the names registered. A missing folder, a bad manifest, a failed load
# or a Sonic Pi whose registry has changed shape registers nothing, says why in
# the log and leaves Bandstand on Sonic Pi's own synths; ensure_defaults then
# swaps any custom synth a config names for a built-in one.
define :load_custom_synths do |dir|
  manifest = File.join(dir, 'synths.json')
  compiled = File.join(dir, 'compiled')
  unless File.file?(manifest) && File.directory?(compiled)
    puts "custom synths: none (no #{manifest} and #{compiled})"
    return []
  end
  begin
    specs = JSON.parse(File.read(manifest))['synths']
    load_synthdefs compiled
    names = register_custom_synths(specs)
    puts "custom synths: #{names.join(', ')}"
    names
  rescue StandardError => e
    puts "custom synths not loaded: #{e.class}: #{e.message}"
    []
  end
end

# Enters each manifest entry in Sonic Pi's synth registry; returns the names.
#
# A name Sonic Pi already uses for a synth of its own is skipped, never
# replaced: a later Sonic Pi could add a synth of the same name, and its own
# should win. (tests/test_synths.rb fails on such a clash, to prompt a rename.)
# Registering again -- Bandstand run a second time -- replaces our own entries.
define :register_custom_synths do |specs|
  registry = SonicPi::Synths::BaseInfo.get_all
  info_class = custom_synth_info_class
  specs.map { |spec|
    key = spec['name'].to_sym
    held = registry[key]
    if held && !held.scsynth_name.start_with?('bandstand-')
      puts "custom synth #{key} skipped: Sonic Pi has a synth of that name"
      next
    end
    registry[key] = info_class.new(spec)
    spec['name']
  }.compact
end

# Whether Sonic Pi plays name with one of our synths: false for its own, and
# for a name it does not know. Our entries are the ones whose SynthDef is named
# bandstand-..., the same test register_custom_synths makes.
define :custom_synth? do |name|
  held = SonicPi::Synths::BaseInfo.get_all[name.to_s.to_sym]
  !!held && held.scsynth_name.to_s.start_with?('bandstand-')
end

# The class of a custom synth's registry entry. Sonic Pi has one class per
# synth; one class serves all of these, reading the particulars from the
# manifest entry it is given. Subclassing SonicPiSynth is what lists it in
# synth_names, and it brings Sonic Pi's metadata for the standard opts: which
# are scaled to the BPM, and that note is a note.
define :custom_synth_info_class do
  Class.new(SonicPi::Synths::SonicPiSynth) do
    def initialize(spec)
      @spec = spec
      super()
    end

    def name; @spec['title']; end
    def synth_name; @spec['name']; end
    # synths.scd names every SynthDef bandstand-<name>
    def prefix; 'bandstand-'; end
    def introduced; SonicPi::Version.new(5, 0, 0); end
    def trigger_with_logical_clock?; true; end
    def doc
      return "#{@spec['doc']} Made for Bandstand." if @spec['source'].to_s.start_with?('synthdefs/')
      "#{@spec['doc']} By #{@spec['credit']}, adapted for Bandstand."
    end

    # synths.scd reads these from the compiled design, so they are the synth's
    # own defaults -- which matters, because Sonic Pi sends only the opts a
    # call gives (and the BPM-scaled ADSR times) and the synth supplies the
    # rest. decay_level -1 means "as sustain_level", which Sonic Pi writes as
    # :sustain_level.
    def arg_defaults
      @arg_defaults ||= @spec['args'].each_with_object({}) do |(k, v), h|
        h[k.to_sym] = (k == 'decay_level' && v == -1) ? :sustain_level : v
      end
    end
  end
end
