#######################
# lib-sample.rb
# custom sample warm-up library
# author: Garen H.
#######################

# Loads a custom sample into memory and, when asked, forces its onset
# analysis, so the first beat that plays it lands on time.
#
# Two distinct costs are moved off the audio thread here:
#   - the buffer read. On a cache miss `sample` loads in an in_thread, so the
#     hit still fires but late.
#   - onset detection, which shells out to the bundled `aubio_onset` binary
#     and blocks while it runs: ~58ms for a 30s excerpt against ~9ms for a
#     built-in. Paid only when a drum has `random` on, since that is what
#     sets `onset: pick` in play_drum.
#
# Sonic Pi memoizes both (the buffer in the studio's sample cache, the onsets
# on the SampleBuffer), so calling this repeatedly costs a hash lookup.
# Built-in samples are skipped: they are short, and Sonic Pi ships them.
#
# NEVER call this from a live loop -- it is the blocking work the loops are
# being protected from. Startup, config open and OSC handlers only.
define :warm_sample do |ref, needs_onsets=false|
  return false unless custom_sample?(ref)
  path = cfg_sample_path(ref)
  begin
    # Graceful degradation: a pack that is missing (unmounted drive, config
    # from another machine) must not take down startup or the OSC monitor
    # loop. Leave it cold; `sample` will skip the unresolvable path itself.
    return false unless File.exist?(path)
    buf = sample_buffer(path)
    buf.onsets if needs_onsets
    # Track what we have warmed so cool_unused_samples can free it later;
    # Sonic Pi exposes no way to enumerate loaded buffers.
    set :warmed_samples, ((get(:warmed_samples) || []) + [path]).uniq
    return true
  rescue Exception => e
    puts "warm_sample: could not warm #{ref} (#{e.message})"
    return false
  end
end

# Warms every custom sample a config can reach without further loading: each
# drum's current sample, plus its favourites, which the prev/next buttons
# cycle through live. Onsets are forced per drum, only where `random` is on.
#
# Called on startup and whenever a config is opened -- never from a live loop.
define :warm_drum_samples do |cfg|
  warmed = 0
  bytes = 0
  ['kick', 'snare', 'cymbal'].each do |d|
    drum = cfg['drums'][d]
    needs_onsets = drum['random'] ? true : false
    refs = [drum['sample']] + (drum['fav'] || [])
    refs.uniq.each do |ref|
      next unless custom_sample?(ref)
      if warm_sample(ref, needs_onsets)
        warmed += 1
        begin
          bytes += File.size(cfg_sample_path(ref))
        rescue Exception
          # size is only for the log line; never let it break warming
        end
      end
    end
  end
  if warmed > 0
    puts "warmed #{warmed} custom sample(s), #{(bytes / 1_048_576.0).round(1)}MB on disk " \
         "(roughly double that resident, buffers are float32)"
  end
  warmed
end

# MANUAL utility -- deliberately not wired to any automatic path.
#
# Frees every custom sample buffer this session warmed that the given config no
# longer references. Run it from the Sonic Pi buffer between pieces if a long
# session has accumulated more than you want to hold:
#
#   cool_unused_samples cfg
#
# It is not called automatically when a drum switches away from a sample, even
# though that is the moment the memory could be released. `sample_free` frees
# the buffer immediately, and a sample just switched away from may well still
# be sounding -- a long release, or a 30s excerpt part-way through. Freeing a
# buffer out from under a playing node is an audible glitch at best. Memory
# growth here is slow, visible in the log line above, and recoverable; a glitch
# mid-set is none of those things.
define :cool_unused_samples do |cfg|
  warmed = get(:warmed_samples) || []
  return 0 if warmed.empty?

  keep = []
  ['kick', 'snare', 'cymbal'].each do |d|
    drum = cfg['drums'][d]
    keep << drum['sample']
    keep.concat(drum['fav'] || [])
  end
  keep = keep.select { |r| custom_sample?(r) }.map { |r| cfg_sample_path(r) }.uniq

  drop = warmed - keep
  return 0 if drop.empty?

  begin
    sample_free(*drop)
  rescue Exception => e
    puts "cool_unused_samples: #{e.message}"
    return 0
  end
  set :warmed_samples, (warmed - drop)
  puts "freed #{drop.length} custom sample buffer(s)"
  drop.length
end
