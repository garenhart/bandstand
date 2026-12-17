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

# ---------------------------------------------------------------------------
# Dice pool
#
# With `dice` on, play_drum picks a different sample every active beat, drawn
# from '_dice_paths' and nothing else: the audio thread can afford neither a
# path resolution nor a cold buffer, since an unwarmed sample loads in an
# in_thread and the hit then fires late.
#
# The pool is a drum's favourites, which is what makes it safe. Everything in
# it is already warm -- warm_drum_samples warms every favourite on startup and
# on config open, and a favourite added mid-set is the sample just selected, so
# it was warmed when it was chosen. Nothing is warmed here and no memory is
# held beyond what favourites already cost.
#
# The list itself is built by dice_paths_for, over in lib-util.rb beside
# cfg_sample_path: ensure_defaults needs it, and lib-io.rb reads
# lib-defaults.rb before this file is loaded.
# ---------------------------------------------------------------------------

# Rebuilds one drum's pool and republishes drum state. Call it wherever the
# favourites or the current sample change -- never from a live loop.
define :refresh_dice_paths do |cfg, inst|
  cfg['drums'][inst]['_dice_paths'] = dice_paths_for(cfg['drums'][inst])
  init_time_state_drums cfg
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

# ---------------------------------------------------------------------------
# Attribution export
#
# Citizen DJ ships a per-recording credit file with every pack --
# attributions/[item_name]_[item_id].txt -- holding the item's title, URL,
# contributors and a ready-written "Suggested credit:" line. The index groups
# clips under exactly that id, so the file is found by lookup rather than by
# parsing it back out of a clip filename.
#
# These read the pack index through helpers defined in lib-osc.rb, which loads
# after this file. That is fine: `define` binds at call time, and nothing here
# runs before the whole library is loaded.
# ---------------------------------------------------------------------------

# The attribution file for a clip reference, or nil when the pack does not
# ship one (or the ref is a built-in).
define :attribution_path do |ref|
  return nil unless custom_sample?(ref)
  sg = sample_group(ref)
  pack, _folder = split_group(sg)
  item = item_of_ref(sg, ref)
  return nil unless item
  path = get(:smp_path) + pack.to_s + "/attributions/" + item.to_s + ".txt"
  File.exist?(path) ? path : nil
end

# Pulls the fields worth reproducing out of an attribution file. Returns nil
# rather than raising if the file is unreadable or shaped differently -- a
# pack from outside Citizen DJ is allowed to have no credit file at all.
define :parse_attribution do |path|
  begin
    text = File.read(path)
    field = lambda do |name|
      m = text.match(/^#{name}:[^\S\n]*(.*)$/)
      m && !m[1].strip.empty? ? m[1].strip : nil
    end
    # The credit is a paragraph under its own heading, not an inline field.
    cm = text.match(/^Suggested credit:[^\S\n]*\n(.*?)(?:\n[^\S\n]*\n|\z)/m)
    {
      'title'        => field.call('Title'),
      'url'          => field.call('URL'),
      'contributors' => field.call('Contributors'),
      'credit'       => cm ? cm[1].strip.gsub(/\s*\n\s*/, " ") : nil
    }
  rescue Exception => e
    puts "parse_attribution: #{File.basename(path)} (#{e.message})"
    nil
  end
end

# The rights paragraph from a pack's own README, so an exported file stands on
# its own without sending the reader back to the pack.
define :pack_rights do |pack|
  path = get(:smp_path) + pack.to_s + "/README.txt"
  return nil unless File.exist?(path)
  begin
    text = File.read(path)
    m = text.match(/^Rights and access:[^\S\n]*\n(.*?)(?:\n[^\S\n]*\n|\z)/m)
    m ? m[1].strip.gsub(/\s*\n\s*/, " ") : nil
  rescue Exception
    nil
  end
end

# Every custom sample a config can reach, as {ref => [drums that use it]}.
# Favourites are included: the prev/next buttons can bring any of them into
# play during a set, so a credit file that listed only the three current
# samples would be wrong the moment one was tapped.
define :config_sample_credits do |cfg|
  used = {}
  ['kick', 'snare', 'cymbal'].each do |d|
    drum = cfg['drums'][d]
    next unless drum
    refs = [drum['sample']] + (drum['fav'] || [])
    refs.each do |ref|
      next unless custom_sample?(ref)
      used[ref.to_s] ||= []
      used[ref.to_s] << d unless used[ref.to_s].include?(d)
    end
  end
  used
end

# Writes "<config>_attributions.txt" beside a saved config and returns its
# basename, or nil when the config uses no custom samples -- which is every
# config that predates sample packs, so the save path is unchanged for them.
#
# Called from the save handler, well off any audio thread.
define :export_attributions do |cfg, config_path_saved|
  used = config_sample_credits(cfg)
  return nil if used.empty?

  # Group by pack so each pack's rights statement is written once.
  by_pack = {}
  used.each do |ref, drums|
    pack, _f = split_group(sample_group(ref))
    (by_pack[pack.to_s] ||= []) << [ref, drums]
  end

  out = []
  cfg_name = File.basename(config_path_saved)
  out << "Attribution for #{cfg_name}"
  out << "Generated #{Time.now.strftime('%Y-%m-%d %H:%M')} by Bandstand"
  out << ""
  out << "#{used.length} sample(s) from #{by_pack.length} pack(s), counting each drum's"
  out << "favourites: the prev/next buttons can bring any of them into play mid-set."
  out << ""

  by_pack.keys.sort.each do |pack|
    out << "=" * 72
    out << "#{pack_full_name(pack)}  (#{pack})"
    rights = pack_rights(pack)
    out << ""
    if rights
      out << "Rights and access:"
      out << rights
      out << ""
    end

    # One entry per source recording, not per clip: several clips of the same
    # recording share a credit, and repeating it would bury the list.
    by_item = {}
    by_pack[pack].each do |ref, drums|
      path = attribution_path(ref)
      key = path || "__unknown__"
      by_item[key] ||= { 'refs' => [], 'drums' => [] }
      by_item[key]['refs'] << ref
      by_item[key]['drums'].concat(drums)
    end

    by_item.keys.sort.each do |path|
      entry = by_item[path]
      info = path == "__unknown__" ? nil : parse_attribution(path)
      out << "-" * 72
      if info
        out << "Title:        #{info['title']}" if info['title']
        out << "Contributors: #{info['contributors']}" if info['contributors']
        out << "URL:          #{info['url']}" if info['url']
        out << "Used by:      #{entry['drums'].uniq.sort.join(', ')}"
        out << ""
        out << "Credit: #{info['credit']}" if info['credit']
      else
        # No credit file: name the clips anyway so nothing is silently dropped.
        out << "No attribution file found for:"
        out << "Used by:      #{entry['drums'].uniq.sort.join(', ')}"
      end
      out << ""
      out << "Clips used:"
      entry['refs'].sort.each { |r| out << "  #{r}" }
      out << ""
    end
  end

  dest = config_path_saved.sub(/\.json\z/, "") + "_attributions.txt"
  begin
    File.write(dest, out.join("\n") + "\n")
  rescue Exception => e
    puts "export_attributions: #{e.message}"
    return nil
  end
  File.basename(dest)
end
