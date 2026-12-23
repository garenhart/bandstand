#######################
# lib-osc.rb
# osc library
# author: Garen H.
#######################

# directs osc message to open stage control
define :osc_ctrl do |path, *args|
  osc_send get(:ctrl_ip), get(:ctrl_port), path, *args
end

# populate osc variable with the list of SPi fx names
define :init_osc_fx do
  osc_ctrl "/fx_names", "{\"None\": \"none\", #{build_json_choices(fx_names)}}"
end

# Populates favorites dropdown for any non-drum instrument
define :init_osc_synths_fav_inst do |cfg, inst|
  root = cfg_inst_root(cfg, inst)
  fav = root['fav'] || []
  osc_ctrl "/synths_fav_#{inst}", "{#{synth_choices(fav)}}"
end

# populates osc variable with the list of SPi synth names
define :init_osc_synths do
  osc_ctrl "/synths", "{#{synth_choices(synth_names)}}"
end

# The icon that marks what Bandstand adds to Sonic Pi's own: a custom synth
# (synthdefs/) in the synth lists, a sample pack folder in the drums' group
# pane. A Font Awesome 6 Free name, which Open Stage Control draws where a
# label has "^name". The group panes' css right-aligns it by its class,
# fa-<name>, since Favorites and the page arrows carry icons that stay put:
# change the three *_inst_groups widgets' css along with this.
define :custom_icon do
  "sliders"
end

# A synth list's entries, as build_json_choices gives them, except that a
# custom synth's label ends with its icon, setting it apart from Sonic Pi's
# own; the synth lists' css puts the icon at the right edge of the cell. Only
# the label changes: the value sent back is still the synth's name.
define :synth_choices do |names|
  names.map { |n|
    label = split_and_capitalize(n.to_s, "_")
    label = "#{label} ^#{custom_icon}" if custom_synth?(n)
    "\"#{label}\": \"#{n}\""
  }.join(", ")
end

# ---------------------------------------------------------------------------
# Custom sample packs are browsed in two or three levels:
#     pack/folder  ->  [ source recording ]  ->  clip
#
# Every pane sends one page at a time (see pane_window in lib-util.rb), so a
# payload never depends on how long the list is: osc_send is UDP and caps near
# 64KB, and no page comes close. What a long list still costs is tapping -- a
# few thousand clips is well over a hundred pages. So a folder keeps the middle
# level whenever picking a source recording narrows the choice, and is browsed
# flat in two panes when it would not, each clip's label then carrying its
# recording's name ahead of the slice id. folder_flat? decides from the shape
# of the folder, never its name: excerpts and one-shots alike can go either way.
#
# scripts/index_samples.py builds the grouping ahead of time, so nothing here
# lists a directory of thousands of files mid-set.
# ---------------------------------------------------------------------------

# Loads <smp_path>/<pack>/index.json, or nil when the pack has no index.
# Held in a Ruby global rather than Time State: the parsed index is a few MB
# and Time State would copy it on every get. UI path only, never a live loop.
# Only a loaded index is kept. fetch_pack.py unpacks before it indexes, and
# the group list can be sent in between (by re-running bandstand.rb, or an
# Open): a missing or half-written index is looked for again next time rather
# than remembered, which hid the finished pack until Sonic Pi restarted.
define :sample_index do |pack|
  $bandstand_index ||= {}
  unless $bandstand_index.key?(pack)
    path = get(:smp_path) + pack.to_s + "/index.json"
    idx = File.exist?(path) ? (readJSON(path) rescue nil) : nil
    $bandstand_index[pack] = idx if idx
  end
  $bandstand_index[pack]
end

# Forgets cached indexes, for after re-running scripts/index_samples.py.
define :reload_sample_index do
  $bandstand_index = {}
  $bandstand_packs = nil
  init_osc_sample_groups
end

# Prefers the manifest's 'short' label: the group pane is only ~165px wide, and
# a collection's full title followed by ": excerpts" is clipped at both ends.
# 'name' stays the full title, since that is what attribution export needs.
define :pack_name do |pack|
  $bandstand_packs ||= ((readJSON(get(:ss_path) + "sample_packs.json")['packs'] rescue nil) || {})
  entry = $bandstand_packs[pack.to_s]
  (entry && (entry['short'] || entry['name'])) || pack.to_s
end

# The pack's full title, for attribution export: a credit file has room for a
# collection's whole name and no business abbreviating it. Falls back to the
# short label, then to the directory name.
define :pack_full_name do |pack|
  $bandstand_packs ||= ((readJSON(get(:ss_path) + "sample_packs.json")['packs'] rescue nil) || {})
  entry = $bandstand_packs[pack.to_s]
  (entry && (entry['name'] || entry['short'])) || pack.to_s
end

# Every directory under the samples root -- each is a candidate pack.
define :installed_packs do
  root = get(:smp_path)
  return [] unless File.directory?(root)
  Dir.entries(root).sort.reject { |e| e.start_with?(".") }
     .select { |e| File.directory?(File.join(root, e)) }
end

# Splits a custom group value into [pack, folder]; folder is "" at pack root.
define :split_group do |sg|
  parts = sg.to_s.split("/", 2)
  [parts[0], parts[1] || ""]
end

# The items (source recordings) of a pack folder, straight from the index.
define :sample_items do |sg|
  pack, folder = split_group(sg)
  idx = sample_index(pack)
  return [] unless idx && idx['folders'] && idx['folders'][folder]
  idx['folders'][folder]['items'] || []
end

# Clips held in a pack folder, straight from the index header.
define :folder_clip_count do |sg|
  pack, folder = split_group(sg)
  idx = sample_index(pack)
  return 0 unless idx && idx['folders'] && idx['folders'][folder]
  idx['folders'][folder]['count'] || 0
end

# True when a folder is browsed as one flat list in two panes, with no
# recording level in between: when it is small, or when its recordings hold
# too few clips each for picking one to narrow anything (pane_flat_max and
# pane_flat_ratio in lib-util.rb). Unindexed packs answer false and fall back
# to the selected sample alone, as before.
define :folder_flat? do |sg|
  n = folder_clip_count(sg)
  return false unless n > 0
  return true if n <= pane_flat_max
  recs = sample_items(sg).length
  recs > 0 && n <= recs * pane_flat_ratio
end

# Every clip in a pack folder as [label, config ref]. The label is qualified
# with its source recording, since without an item level the bare "001 @ 0:02"
# would say nothing about which recording it came from.
define :sample_flat_clips do |sg|
  pack, folder = split_group(sg)
  prefix = folder.empty? ? pack : "#{pack}/#{folder}"
  sample_items(sg).flat_map do |item|
    item['clips'].map { |label, file| ["#{item['label']} #{label}", "#{prefix}/#{file}"] }
  end
end

# Sends one page of a pane's choices, then restores the switch's selection.
define :publish_pane do |var_path, ctrl_path, pairs, page, selected|
  # Every pane publishes through here, so this is the one place that has to
  # guarantee no two rows share a label -- see uniquify_labels. It runs on the
  # whole list rather than the page, so an entry's label does not shift about
  # as the pages turn.
  pairs = uniquify_labels(pairs)
  osc_ctrl var_path, build_pane_values(pane_window(pairs, page))
  return unless ctrl_path && selected
  # Only restore the selection when it is on the page just sent. A switch set
  # to a value none of its entries carries falls back to index 0 -- which, on
  # the _inst pane, is what put "0" in the modal button label. Off its page the
  # switch shows nothing selected instead, which costs nothing: the arrows are
  # the only entries there to act on.
  i = pane_index_of(pairs, selected)
  return unless i && pane_page_of(i, pairs.length) == page.to_i % pane_pages(pairs.length)
  osc_ctrl ctrl_path, selected.to_s
end

# The full list behind a drum's sample pane, rebuilt from the group it is
# browsing and, for a folder that keeps its item level, the item showing. An
# arrow tap needs this: the switch only ever holds one page, so turning it
# means re-deriving the whole list rather than reading it back from the UI.
define :inst_pane_pairs do |drum, cfg|
  sg = get("#{drum}_browse_group".to_sym) ||
       sample_group(cfg['drums'][drum]['sample']).to_sym
  if custom_sample?(sg)
    return sample_flat_clips(sg) if folder_flat?(sg)
    item = get("#{drum}_browse_item".to_sym) ||
           item_of_ref(sg, cfg['drums'][drum]['sample'])
    return sample_clips(sg, item)
  end
  sn = sg == :favorites ? sample_favorites("/#{drum}_inst_v", cfg) : sample_names(sg)
  return [] if sn.nil?
  sn.to_a.map { |r| [sample_label(r), r.to_s] }
end

# Index of the pair carrying a given value, or nil. Used to open a pane on the
# page that already holds the current selection rather than on page 1.
define :pane_index_of do |pairs, value|
  return nil if value.nil?
  v = value.to_s
  pairs.to_a.index { |_, pv| pv.to_s == v }
end

# One item's clips as [label, full config ref] pairs, ready for the dropdown.
define :sample_clips do |sg, item_id|
  pack, folder = split_group(sg)
  items = sample_items(sg)
  item = items.find { |i| i['id'] == item_id.to_s } || items.first
  return [] unless item
  prefix = folder.empty? ? pack : "#{pack}/#{folder}"
  item['clips'].map { |label, file| [label, "#{prefix}/#{file}"] }
end

# Which item holds a given sample reference, or nil if it is not in this folder.
define :item_of_ref do |sg, ref|
  file = File.basename(ref.to_s)
  found = sample_items(sg).find { |i| i['clips'].any? { |c| c[1] == file } }
  found && found['id']
end


# populates osc variable with the list of SPi sample group names,
# followed by one entry per folder of each indexed custom pack
# The group pane's entries as [label, value]. Built-in group labels keep the
# capitalisation build_json_choices gave them, so their rows are unchanged.
# A pack folder's label ends with custom_icon, as a custom synth's does.
define :sample_group_pairs do
  # Favorites first. It is the row reached for most mid-set, and the list grows
  # by two rows with every pack installed: with four packs it is 27 rows, one
  # past a page, and in last place Favorites sat behind a page arrow.
  pairs = [["^heart Favorites", "favorites"]]
  # .to_a first: sample_groups returns a ring, SPVector#map returns another
  # ring, and a ring has no "<<" -- Sonic Pi reports that as "doesn't know a
  # function called <<". Same for sample_names below.
  pairs.concat(sample_groups.to_a.map { |g| [split_and_capitalize(g.to_s, "_"), g.to_s] })
  installed_packs.each do |pack|
    idx = sample_index(pack)
    next unless idx && idx['folders']
    idx['folders'].each_key do |folder|
      value = folder.empty? ? pack : "#{pack}/#{folder}"
      label = folder.empty? ? pack_name(pack) : "#{pack_name(pack)}: #{folder}"
      pairs << ["#{label} ^#{custom_icon}", value]
    end
  end
  pairs
end

# Unlike the item and sample panes, /sample_groups is a single variable shared
# by all three drums, so its page is global too: turning it in one drum's modal
# turns it in the others. That only shows once the list passes pane_page_fit
# (26 rows) -- 19 built-in groups, Favorites and two rows per pack, so from the
# fourth pack on. Favorites leads the list so it is on page 1 regardless.
define :init_osc_sample_groups do
  pairs = sample_group_pairs
  publish_pane "/sample_groups", nil, pairs, (get(:sample_groups_page) || 0), nil
end

# Fills the item level and returns the item that should be shown selected:
# the one holding the drum's current sample, else the folder's first.
define :init_osc_sample_items do |drum, sg, current_ref|
  items = sample_items(sg)
  pairs = items.map { |i| [i['label'], i['id']] }
  sel = item_of_ref(sg, current_ref) || (items.first && items.first['id'])
  # Open on the page that already holds the current recording, not on page 1.
  page = pane_page_of(pane_index_of(pairs, sel), pairs.length)
  set "#{drum}_items_page".to_sym, page
  # Which item the sample pane is showing, so an arrow there can rebuild it.
  set "#{drum}_browse_item".to_sym, sel.to_s if sel
  publish_pane "/#{drum}_inst_items_v", "/#{drum}_inst_items", pairs, page, sel
  sel
end

# get the drum portion of an inst target string (e.g. "/kick_inst_v" -> "kick")
define :drum_of_target do |target|
  target.split("_")[0].split("/")[1]
end

define :sample_favorites do |target, cfg|
  d = drum_of_target(target)
  # return the ring of favorite samples from cfg[drums][d][fav] if it exists
  return cfg['drums'][d]['fav'].map {|s| s.to_sym} if cfg['drums'][d]['fav'] != nil
end

# populates osc variable target with the list of SPi sample names
# for the specified sample group sg
define :init_osc_samples do |target, sg, cfg|
  return if target.nil? || sg.nil?

  drum = drum_of_target(target)

  if custom_sample?(sg)
    current = cfg['drums'][drum]['sample']

    if folder_flat?(sg)
      # Small enough to browse whole: no item level, so clear it and let the
      # switch collapse (a hidden widget takes no space in the modal).
      osc_ctrl "/#{drum}_inst_items_v", "{}"
      clips = sample_flat_clips(sg)
    else
      item = init_osc_sample_items(drum, sg, current)
      clips = sample_clips(sg, item)
    end

    # Pack installed but not indexed: offer the selected sample on its own, so
    # the switch still holds an entry matching its value. An empty list makes
    # the switch fall back to 0, which propagates into the modal button label.
    clips = [[sample_label(current), current.to_s]] if clips.empty?
    page = pane_page_of(pane_index_of(clips, current), clips.length)
    set "#{drum}_inst_page".to_sym, page
    publish_pane target, "/#{drum}_inst", clips, page, current
    return
  end

  # Built-in group or favourites: no item level either.
  osc_ctrl "/#{drum}_inst_items_v", "{}"
  sn = sg == :favorites ? sample_favorites(target, cfg) : sample_names(sg)
  return if sn.nil?

  pairs = sn.to_a.map { |r| [sample_label(r), r.to_s] }
  page = pane_page_of(pane_index_of(pairs, cfg['drums'][drum]['sample']), pairs.length)
  set "#{drum}_inst_page".to_sym, page
  publish_pane target, nil, pairs, page, nil
end

define :init_osc_keyboard do |tonic, mode|
  scale_notes = scale tonic, mode
  # Build the note list from the ring directly rather than scraping its to_s.
  # Sonic Pi 5 RC2 made SPVector store list.to_a, so a scale's ring now prints
  # as "(ring 60, 62, ...)" instead of wrapping the Scale object and its
  # "[60, 62, ...]"; the old bracket scrape then returned nil and osc_send
  # rejected it with "Unknown arg type to encode: nil".
  sn = scale_notes.to_a.join(", ")
  osc_ctrl "/scale_notes", sn
  # for note in 21..107
  #   osc_ctrl "/keyboard_scale", note, (scale_notes.to_a.include? note) ? 1 : 0
  # end
end

define :init_osc_update_drums do |cfg|
  osc_ctrl "/drums_auto", cfg['drums']['auto'] ? 1 : 0
end

define :init_osc_update_bass do |cfg|
  osc_ctrl "/bass_auto", cfg['bass']['auto'] ? 1 : 0
  osc_ctrl "/bass_rec", get(:bass_rec) ? 1 : 0
  osc_ctrl "/bass_del", 0
end

define :init_osc_update_chord do |cfg|
  osc_ctrl "/chord_auto", cfg['chord']['auto'] ? 1 : 0
  osc_ctrl "/chord_rec", get(:chord_rec) ? 1 : 0
  osc_ctrl "/chord_del", 0
end

define :init_osc_updates do |cfg|
  init_osc_update_drums cfg
  init_osc_update_bass cfg
  init_osc_update_chord cfg
end

define :init_osc_drum do |d, gr_ctrl, inst_ctrl, cfg|
  # get the sample group for the drum ('favorites' if the selected sample is also in the favorites list)
  sample_gr = inst_fav?(cfg, d, cfg['drums'][d]['sample']) ? 'favorites' : sample_group(cfg['drums'][d]['sample'])
  osc_ctrl "/#{d}_on", cfg['drums'][d]['on'] ? 1 : 0
  osc_ctrl "/#{d}_amp", cfg['drums'][d]['amp']
  osc_ctrl "/#{d}_range", *cfg['drums'][d]['range']
  osc_ctrl "/#{d}_random", cfg['drums'][d]['random'] ? 1 : 0
  osc_ctrl "/#{d}_reverse", cfg['drums'][d]['reverse'] ? 1 : 0
  osc_ctrl "/#{d}_pitch_shift", cfg['drums'][d]['pitch_shift']
  osc_ctrl "/#{d}_dice", cfg['drums'][d]['dice'] ? 1 : 0

  osc_ctrl gr_ctrl, sample_gr
  # The group the user is browsing can drift from the current sample's group,
  # so the item handler cannot re-derive it. Remember it here and on every
  # group change.
  set "#{d}_browse_group".to_sym, sample_gr.to_sym
  init_osc_samples inst_ctrl + "_v", sample_gr.to_sym, cfg
  osc_ctrl inst_ctrl, (cfg['drums'][d]['sample'])
  osc_ctrl "/#{d}_fav", inst_fav?(cfg, d, cfg['drums'][d]['sample']) ? 1 : 0 # set fav button
 
  # populate drum beats osc widget with the beats from string
  # beat_count = cfg['drums'][d]['beats'].length  
  # beat_count.times do |i|
  #   osc_ctrl "/#{d}_beats/#{i}", cfg['drums'][d]['beats'][i] #should figure out how to populate beats without looping through array
  # end

  # populate drum beats osc widget with the beats from string
  # sending one osc message with entire string and parsing in open stage control
  # is a better idea than sending individual messages for each beat (above)
  # because sending individual messages is slow and causes a time lag
  osc_ctrl "/#{d}_beats_v", cfg['drums'][d]['beats']
  #set (d.to_sym), cfg['drums'][d]['beats'] #set the beats to for the drum
end

define :init_osc_drums do |cfg|
  osc_ctrl "/beat_pt_count", cfg['drums']['count']
  osc_ctrl "/drum_tempo_factor", cfg['drums']['tempo_factor']
  init_osc_drum "kick", "/kick_inst_groups", "/kick_inst", cfg
  init_osc_drum "snare", "/snare_inst_groups", "/snare_inst", cfg
  init_osc_drum "cymbal", "/cymbal_inst_groups", "/cymbal_inst", cfg
end

define :update_osc_bass_points do |cfg|
  bass = cfg['bass']
  # Send the count as the first arg of /bass_points instead of a separate
  # /bass_pt_count message, so the UI sets it synchronously before rebuilding
  # the points. Prevents the duplication race where the ovals don't redraw even
  # though the count and sound do. (Mirrors the drum_dup_data race fix.)
  osc_ctrl "/bass_tempo_factor", bass['tempo_factor']
  tonic_names = notes_to_names(bass['tonics'])
  pos = bass['pattern'].flat_map {|x| [x, 0]}
  osc_ctrl("/bass_points", bass['count'], *tonic_names, *pos)
end

define :update_osc_chord_points do |cfg, refresh_keyboard=true|
  chord = cfg['chord']
  # Count rides along as the first arg of /chord_points (see update_osc_bass_points).
  osc_ctrl "/chord_tempo_factor", chord['tempo_factor']
  tonic_names = notes_to_names(chord['tonics'])
  pos = chord['pattern'].flat_map {|x| [x, 0]}
  osc_ctrl("/chord_points", chord['count'], *tonic_names, *pos)
  update_scale_match cfg, refresh_keyboard
end

# /scale_match tests every chord tonic, so it must be re-sent whenever the tonics
# list changes. The keyboard note list depends only on tonics[0] and the scale, so
# callers that merely append a tonic can pass refresh_keyboard=false: building the
# scale and sending /scale_notes is real work to repeat, and add_tonic_chord runs
# this on the :midi_chord live loop for every recorded note.
define :update_scale_match do |cfg, refresh_keyboard=true|
  osc_ctrl("/scale_match", (notes_in_scale cfg['chord']['tonics'], cfg['scale'], cfg['chord']['tonics'][0]) ? 1 : 0)
  init_osc_keyboard(cfg['chord']['tonics'][0], cfg['scale']) if refresh_keyboard
end

# set the fx values for the specified prefix, e.g. solo, bass, chord
define :set_fx do |prefix, cfg|
  fx_max = 1

  inst_root = cfg_inst_root cfg, prefix

  for i in 0..fx_max
    osc_ctrl "/#{prefix}_fx#{i+1}_fx", inst_root['fx'][i][0]
    update_osc_fx_option_names prefix, inst_root['fx'][i][0], i+1

    if inst_root['fx'][i][1].is_a? Array
      osc_ctrl "/#{prefix}_fx#{i+1}_opt1_value", *inst_root['fx'][i][1]
    else
      osc_ctrl "/#{prefix}_fx#{i+1}_opt1_value", *[inst_root['fx'][i][1], inst_root['fx'][i][1]]
    end

    if inst_root['fx'][i][2].is_a? Array
      osc_ctrl "/#{prefix}_fx#{i+1}_opt2_value", *inst_root['fx'][i][2]
    else
      osc_ctrl "/#{prefix}_fx#{i+1}_opt2_value", *[inst_root['fx'][i][2], inst_root['fx'][i][2]]  
    end
  end
end

define :update_osc_fx_option_names do |prefix, fx, fx_num|
  osc_ctrl "/#{prefix}_fx#{fx_num}_opt1_name/label", fx_option_name(fx, 1)
  osc_ctrl "/#{prefix}_fx#{fx_num}_opt2_name/label", fx_option_name(fx, 2)
end

define :init_osc_inst_envelope do |prefix, cfg|
  inst_root = cfg_inst_root cfg, prefix
  if inst_root['adsr'] == nil
    osc_ctrl "/#{prefix}_env_adsr", *[0, 1, 0, 1, 0, 1, 1, 0]
  else
    osc_ctrl "/#{prefix}_env_adsr", *inst_root['adsr']
  end
end

define :init_osc_inst_envelopes do |cfg|
  init_osc_inst_envelope "solo", cfg
  init_osc_inst_envelope "bass", cfg
  init_osc_inst_envelope "chord", cfg
  init_osc_inst_envelope "kick", cfg
  init_osc_inst_envelope "snare", cfg
  init_osc_inst_envelope "cymbal", cfg
end

define :init_osc_controls do |cfg, init_presets=false|
  init_osc_updates cfg

  if init_presets
    init_osc_synths
    init_osc_sample_groups
    init_osc_fx
  end

  osc_ctrl "/tempo", cfg['tempo']
  osc_ctrl "/pattern_mode", cfg['pattern_mode']
  osc_ctrl "/pattern", cfg['pattern']
  osc_ctrl "/mode", cfg['mode']
  osc_ctrl "/scale", cfg['scale']
  osc_ctrl "/switch_loop", cfg['loop_mode']
  osc_ctrl "/solo_on", cfg['solo']['on'] ? 1 : 0
  osc_ctrl "/solo_amp", cfg['solo']['amp'] || 0.5
  osc_ctrl "/solo_fav_all", cfg['solo']['fav_all'] ? 1 : 0
  osc_ctrl "/solo_inst", cfg['solo']['inst']
  osc_ctrl "/solo_fav", inst_fav?(cfg, 'solo', cfg['solo']['inst']) ? 1 : 0
  
  osc_ctrl "/bass_on", cfg['bass']['on'] ? 1 : 0
  osc_ctrl "/bass_amp", cfg['bass']['amp']
  osc_ctrl "/bass_fav", inst_fav?(cfg, 'bass', cfg['bass']['synth']) ? 1 : 0
  osc_ctrl "/bass_fav_all", cfg['bass']['fav_all'] ? 1 : 0
  osc_ctrl "/bass_inst", cfg['bass']['synth']

  osc_ctrl "/chord_on", cfg['chord']['on'] ? 1 : 0
  osc_ctrl "/chord_amp", cfg['chord']['amp']
  osc_ctrl "/chord_type", cfg['chord']['type']
  osc_ctrl "/chord_fav", inst_fav?(cfg, 'chord', cfg['chord']['synth']) ? 1 : 0  
  osc_ctrl "/chord_fav_all", cfg['chord']['fav_all'] ? 1 : 0
  osc_ctrl "/chord_inst", cfg['chord']['synth']

  set_fx('solo', cfg)
  set_fx('bass', cfg)
  set_fx('chord', cfg)
  set_fx('kick', cfg)
  set_fx('snare', cfg)
  set_fx('cymbal', cfg)

  init_osc_drums cfg
  update_osc_bass_points cfg
  update_osc_chord_points cfg

  # populate favorite synths
  init_osc_synths_fav_inst cfg, 'solo'
  init_osc_synths_fav_inst cfg, 'bass'
  init_osc_synths_fav_inst cfg, 'chord'
  
  init_osc_inst_envelopes cfg
end
