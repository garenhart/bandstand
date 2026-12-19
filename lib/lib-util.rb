#######################
# lib-util.rb
# utility library
# author: Garen H.
#######################

# 'pseudo'-evenly distributes 'count' positions within number of 'slots'
# returns distributed position for 'item_num' 
define :dist_pos do |item_num, count, slots| 
    pos = item_num * (slots / count) + 1
end

# Splits string 'str' into words based on pattern and capitalizes each word
define :split_and_capitalize do |str, pattern|
    str.split(pattern).map {|x| x.capitalize}.join(" ")
end

# Extracts substring between '[' and ']' from string 'str'
define :extract_between_brackets do |str|
    str[/\[(.*?)\]/m, 1]
end

# Returns time difference in milliseconds between two times
define :time_diff_ms do |start, finish|
    (finish - start) * 1000.0
end

# Returns the next element in the ring after 'element'
# Returns nil if ring is empty or element is not found
define :next_element do |ring, element|
    return nil if ring.empty?
    index = ring.index(element)
    return nil if index.nil?
    next_index = (index + 1) % ring.size
    return ring[next_index]
end

# Returns the previous element in the ring before 'element'
# Returns nil if ring is empty or element is not found
define :prev_element do |ring, element|
    return nil if ring.empty?
    index = ring.index(element)
    return nil if index.nil?
    prev_index = (index - 1) % ring.size
    return ring[prev_index]
end

# Returns true if a sample reference points at a file in the custom samples
# tree rather than one of Sonic Pi's built-ins. The "/" is the discriminator:
# built-in names never contain one ("bd_tek"), custom refs always do
# ("my-pack/one_shots/Kick_ab-123456_001_00-00-17.wav").
define :custom_sample? do |ref|
  ref.to_s.include?("/")
end

# Turns a config sample reference into the argument `sample` should be handed:
# an absolute path for a custom sample, or the bare symbol for a built-in.
# Called only on the load/UI path, never per beat -- see ensure_defaults.
define :cfg_sample_path do |ref|
  custom_sample?(ref) ? get(:smp_path) + ref.to_s : ref.to_sym
end

# A drum's dice pool as resolved `sample` arguments: absolute paths for custom
# samples, bare symbols for built-ins, mixed freely. The pool is the drum's
# favourites, which warm_drum_samples has already warmed -- with `dice` on,
# play_drum indexes this list every active beat and can afford neither a path
# resolution nor a cold buffer.
#
# Never returns an empty list. An empty pool would mean an emptiness test on
# every beat, or an index into nothing; instead a drum with no favourites falls
# back to its own current sample, so rolling simply has no audible effect until
# there is something to roll. The guard lives here, off the audio thread.
#
# It sits beside cfg_sample_path rather than in lib-sample.rb because
# ensure_defaults calls it, and lib-io.rb loads lib-defaults.rb before
# lib-sample.rb is read.
define :dice_paths_for do |node|
  favs = (node['fav'] || []).to_a.reject { |r| r.to_s.empty? }
  paths = favs.map { |r| cfg_sample_path(r) }
  paths.empty? ? [cfg_sample_path(node['sample'])] : paths
end

# Label for a sample choice in the UI: the bare file name for a custom sample
# ("my-pack/excerpts/Kick_x.wav" -> "Kick_x"), and the unchanged name for a
# built-in ("drum_cymbal_closed"), which has no directory or extension to strip.
define :sample_label do |ref|
  File.basename(ref.to_s, ".*")
end

# The complete payload for a pane's `values` property, built from
# [label, value] pairs.
#
# Uses Open Stage Control's {"labels": [...], "values": [...]} form rather than
# a plain {"label": value} object, for one hard reason: a JSON object becomes a
# JS object, and ECMAScript hoists integer-like keys to the front of it in
# numeric order. Recordings titled with digits alone ("1999", "2001") would
# jump ahead of the "^caret-up" row and push the page-up arrow down the list.
# The array form keeps the order exactly as sent -- and tolerates
# repeated labels into the bargain, which the object form could not.
#
# An empty pane still sends "{}" rather than empty arrays: the item pane's
# `visible` expression and the modal's `css` expression both test
# Object.keys(...).length, and {"labels":[],"values":[]} has two keys, so empty
# arrays would read as populated and the pane would never collapse.
#
# JSON.generate does the escaping, so a sample whose name contains a quote or a
# backslash can no longer produce a broken payload.
define :build_pane_values do |pairs|
  pairs = pairs.to_a
  return "{}" if pairs.empty?
  JSON.generate({ "labels" => pairs.map { |l, _| l.to_s },
                  "values" => pairs.map { |_, v| v.to_s } })
end

# ---------------------------------------------------------------------------
# Switch pagination
#
# An Open Stage Control switch clips its own overflow and offers no scrollbar.
# Each entry keeps 4rem of padding above and below, padding does not shrink,
# and the theme sets `html { font-size: 1px }` -- so every row has a hard 8px
# floor and a pane can only ever show popup_height/8 of them. Rows past that
# are laid out invisibly off the bottom with no way to reach them, so a long
# list simply appears to end early, with no sign that more rows exist.
#
# Lists longer than pane_page_fit are therefore served a page at a time, with
# an arrow entry at each end to turn the page. Two properties make this safe:
# pane_page_size plus the two arrows stays within pane_page_fit, and those 26
# rows need only 208px to clear the 8px floor -- so a screen shorter than the
# popup compresses the rows rather than hiding any of them.
#
# Do NOT buy pages back by making the popup taller. popupHeight is deliberately
# 400: the popup is a centred fixed overlay, so a taller one grows upwards as
# well and runs off the top of the screen on the snare and cymbal modals.
# ---------------------------------------------------------------------------

# Entries per page once a list paginates. 24 + 2 arrows = 26 rows, which in the
# 400px popup is ~15px a row -- the density the tabla group already renders at.
define :pane_page_size do
  24
end

# Longest list still served whole. Chosen so that every built-in sample group
# stays single-page and arrow-free: tabla is the largest at 26 entries, and
# that density already renders acceptably today.
define :pane_page_fit do
  26
end

# Clips in a pack folder at or below which it is always browsed flat, in two
# panes, whatever its shape: at 24 a page, 256 clips is 11 pages.
define :pane_flat_max do
  256
end

# Average clips per source recording at or below which a folder is browsed flat
# however large it is. The recording pane only earns its tap when choosing a
# recording narrows the list. With a clip or three per recording it would be
# a near-copy of the flat list with an extra tap in front; with more -- dozens
# of one-shots, or several excerpts cut from one long recording -- picking a
# recording turns a list of many pages into one.
#
# So the layout follows the folder's shape, not its kind: excerpts are usually
# flat and one-shots usually not, but either can go the other way. Size alone
# cannot decide it -- a large folder of short recordings would open a pane in
# which every row leads to just two clips. 4 means a recording must hold more
# than a handful of clips to earn a pane of its own.
define :pane_flat_ratio do
  4
end

# Sentinel values for the two arrow entries. Neither can collide with a sample
# reference: handlers intercept them before anything looks at the value.
define :pane_page_up do
  "__page_up__"
end

define :pane_page_down do
  "__page_down__"
end

# True when a switch sent an arrow rather than a real choice.
define :pane_arrow? do |v|
  s = v.to_s
  s == pane_page_up || s == pane_page_down
end

# Makes a pane's labels unique, numbering only the ones that repeat.
#
# A switch's choices are a JSON object keyed by label, so two entries sharing
# one collapse into a single row and the later entry becomes unreachable.
# Collections do hold different recordings under the same title, each with
# its own clips. Numbering runs in list order, so a given entry keeps the same
# label on every call and whichever page it lands on.
define :uniquify_labels do |pairs|
  # Sonic Pi hands out rings, not Arrays, and an SPVector carries only the
  # handful of methods it defines -- anything else surfaces as "Sonic Pi
  # doesn't know a function called ...". Normalise once, here and in
  # pane_window, so nothing downstream has to care which it was given.
  pairs = pairs.to_a
  counts = Hash.new(0)
  pairs.each { |l, _| counts[l.to_s] += 1 }
  return pairs if counts.values.none? { |c| c > 1 }
  seen = Hash.new(0)
  pairs.map do |label, value|
    key = label.to_s
    next [label, value] if counts[key] == 1
    seen[key] += 1
    ["#{key} (#{seen[key]})", value]
  end
end

# Pages needed for n entries; 1 whenever the list fits whole.
define :pane_pages do |n|
  n <= pane_page_fit ? 1 : ((n + pane_page_size - 1) / pane_page_size)
end

# The page holding entry i of a list of n.
define :pane_page_of do |i, n|
  return 0 if i.nil? || i < 0 || n <= pane_page_fit
  i / pane_page_size
end

# Page number after an arrow tap. Wraps at both ends, matching the ring
# behaviour of prev_fav / next_fav: Ruby's modulo keeps -1 % pages positive.
define :pane_step_page do |page, arrow, n|
  step = arrow.to_s == pane_page_up ? -1 : 1
  (page.to_i + step) % pane_pages(n)
end

# One page of [label, value] pairs with arrows attached, or the list unchanged
# when it fits. The page indicator rides on the down arrow so both arrows stay
# at a fixed, predictable spot: first and last row, every time.
define :pane_window do |pairs, page|
  pairs = pairs.to_a
  return pairs if pairs.length <= pane_page_fit
  pages = pane_pages(pairs.length)
  p = page.to_i % pages
  slice = pairs[p * pane_page_size, pane_page_size] || []
  [["^caret-up", pane_page_up]] +
    slice +
    [["^caret-down #{p + 1}/#{pages}", pane_page_down]]
end

# Returns true if inst is a drum component (kick, snare, cymbal)
define :is_drum? do |inst|
  inst == 'kick' || inst == 'snare' || inst == 'cymbal'
end

# Returns the correct config section for any instrument
define :cfg_inst_root do |cfg, inst|
  is_drum?(inst) ? cfg['drums'][inst] : cfg[inst]
end

# Returns the config key that holds the instrument/sample name
define :inst_name_key do |inst|
  case inst
  when 'solo' then 'inst'
  when 'kick', 'snare', 'cymbal' then 'sample'
  else 'synth'
  end
end

# Whether this Sonic Pi has a synth of that name: its own, or a custom synth
# lib-synths registered. synth_names is a ring, hence to_a before include?.
define :known_synth? do |name|
  synth_names.to_a.include?(name.to_s.to_sym)
end

# The synth a solo, bass or chord section falls back to when its config names
# one this Sonic Pi lacks: the one config/_default.json uses.
define :fallback_synth do |section|
  { 'solo' => 'piano', 'bass' => 'fm', 'chord' => 'piano' }[section]
end

# Returns ADSR envelope parameters as a hash
define :adsr_opts do |adsr|
  { attack: adsr[0], attack_level: adsr[1], decay: adsr[2], decay_level: adsr[3],
    sustain: adsr[4], sustain_level: adsr[5], release: adsr[6], release_level: adsr[7] }
end

# Builds a JSON-like key:value string for OSC dropdown population
define :build_json_choices do |items, format_keys=true|
  items.map { |n|
    k = format_keys ? split_and_capitalize(n.to_s, "_") : n.to_s
    "\"#{k}\": \"#{n}\""
  }.join(", ")
end