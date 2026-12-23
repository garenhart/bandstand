# Browsing panes: pagination, labels, the flat-or-three-panes rule, the group
# pane, and how pack indexes are cached. An Open Stage Control switch has no
# scrollbar and an 8px row floor, so every pane is paged -- see the comments
# above pane_page_size in lib-util.rb and folder_flat? in lib-osc.rb.
require_relative "helper"

def pairs_of(n); (1..n).map { |i| ["item #{i}", "v#{i}"] }; end
def without_arrows(page); page.reject { |_, v| pane_arrow?(v) }; end

# The css of a widget in the Open Stage Control session, by id ("" if absent).
def session_css(id, node = ($session ||= JSON.parse(File.read(ROOT + "osc_controller.json"))))
  case node
  when Hash then return node['css'].to_s if node['id'] == id
                 node.each_value { |c| r = session_css(id, c); return r if r }
  when Array then node.each { |c| r = session_css(id, c); return r if r }
  end
  node.equal?($session) ? "" : nil
end

# A made-up pack index: recs recordings of per clips each, in one folder "f".
def fake_pack(name, recs, per)
  items = (1..recs).map { |r| { 'id' => "rec#{r}_x#{r}", 'label' => "Rec #{r}",
                                'clips' => (1..per).map { |c| ["#{c} @ 0:0#{c % 10}", "rec#{r}_x#{r}_#{c}.wav"] } } }
  $bandstand_index[name] = { 'folders' => { 'f' => { 'count' => recs * per, 'items' => items } } }
  :"#{name}/f"
end
$bandstand_index ||= {}

section "page geometry holds together" do
  check("a full page plus both arrows fits the unpaged limit", pane_page_size + 2 <= pane_page_fit, true)
  check("the unpaged limit clears the 8px row floor in the 400px popup", pane_page_fit * 8 <= 400, true)
end

section "pagination loses, repeats and misplaces nothing" do
  ns = [0, 1, pane_page_fit - 1, pane_page_fit, pane_page_fit + 1, 48, 49, 50, 100, 263, 420]
  ns.each do |n|
    list = pairs_of(n)
    pages = (0...pane_pages(n)).map { |p| pane_window(list, p) }
    want_pages = n <= pane_page_fit ? 1 : (n + pane_page_size - 1) / pane_page_size
    check("#{n} entries: #{want_pages} page(s)", pane_pages(n), want_pages)
    check("#{n} entries: pages joined give back the list, in order", pages.flat_map { |pg| without_arrows(pg) }, list)
    if n > pane_page_fit
      check("#{n} entries: every page opens and closes with an arrow",
            pages.all? { |pg| pg.first[1] == pane_page_up && pg.last[1] == pane_page_down }, true)
      check("#{n} entries: the down arrow counts pages", pages.last.last[0], "^caret-down #{pages.length}/#{pages.length}")
      check("#{n} entries: no page exceeds the unpaged limit", pages.map(&:length).max <= pane_page_fit, true)
      check("#{n} entries: each entry's page is the one holding it",
            (0...n).all? { |i| without_arrows(pages[pane_page_of(i, n)]).include?(list[i]) }, true)
    else
      check("#{n} entries: no arrows on a single page", pages.first.any? { |_, v| pane_arrow?(v) }, false)
    end
  end
  check("paging down from the last page wraps to the first", pane_step_page(4, pane_page_down, 120), 0)
  check("paging up from the first page wraps to the last", pane_step_page(0, pane_page_up, 120), 4)
end

section "labels survive the trip to the UI" do
  check("unique labels are left alone", uniquify_labels([["a", 1], ["b", 2]]), [["a", 1], ["b", 2]])
  check("repeated labels are numbered in order",
        uniquify_labels([["Lantern", 1], ["x", 2], ["Lantern", 3]]), [["Lantern (1)", 1], ["x", 2], ["Lantern (2)", 3]])
  check("an empty pane is sent as {} (the UI tests Object.keys)", build_pane_values([]), "{}")
  # A JSON object keyed by label lost repeated titles and, in JS, hoisted
  # integer-like keys ahead of the page-up arrow.
  tricky = [["^caret-up", pane_page_up], ["1999", "a"], ["2001", "b"], ["Say \"hi\" \\ bye", "c"]]
  check("labels and values keep their order, digits and quotes included",
        parse_pairs(build_pane_values(tricky)), tricky)
end

section "the flat-or-three-panes rule (made-up packs, so it holds whatever is installed)" do
  ratio, cap = pane_flat_ratio, pane_flat_max
  check("a small folder of any shape is flat", folder_flat?(fake_pack("t-small", 8, 30)), true)
  check("exactly at the size cap is flat", folder_flat?(fake_pack("t-cap", 8, cap / 8)), true)
  check("over the cap with dense recordings keeps the recording pane",
        folder_flat?(fake_pack("t-dense", 10, cap / 10 + ratio + 1)), false)
  check("over the cap at exactly the ratio is flat", folder_flat?(fake_pack("t-ratio", cap / ratio + 1, ratio)), true)
  check("over the cap one clip past the ratio keeps the recording pane",
        folder_flat?(fake_pack("t-past", cap / (ratio + 1) + 1, ratio + 1)), false)
  check("one ungrouped bucket of 500 keeps the recording pane", folder_flat?(fake_pack("t-bucket", 1, 500)), false)
  check("an empty folder is not flat", folder_flat?(fake_pack("t-empty", 0, 0)), false)
  check("an unindexed pack is not flat", folder_flat?(:"t-nope/f"), false)
end

section "group pane: Favorites first, then built-ins, then every pack folder" do
  pairs = sample_group_pairs
  check("Favorites is the first row", pairs.first, ["^heart Favorites", "favorites"])
  check("Favorites appears once", pairs.count { |_, v| v == "favorites" }, 1)
  n_builtin = sample_groups.to_a.length
  check("built-ins follow in Sonic Pi's order", pairs[1, n_builtin].map(&:last), sample_groups.to_a.map(&:to_s))
  want = indexed_packs.flat_map { |p| sample_index(p)['folders'].keys.map { |f| "#{p}/#{f}" } }
  check("every installed pack folder is listed after them", pairs[(1 + n_builtin)..].map(&:last), want)
  check("every value is distinct", pairs.map(&:last).uniq.length, pairs.length)

  set :sample_groups_page, 0; reset_osc
  init_osc_sample_groups
  p1 = parse_pairs(sent("/sample_groups"))
  check("page 1 shows Favorites whatever is installed",
        without_arrows(p1).first, ["^heart Favorites", "favorites"])
  cfg = { 'drums' => { 'kick' => { 'sample' => 'bd_tek', 'fav' => %w[bd_haus sn_dub] } } }
  if pane_pages(pairs.length) > 1
    reset_osc; drum_mon(['', 'kick_inst_groups'], 'kick', [pane_page_down], cfg)
    check("a tap on the down arrow turns the shared group page", get(:sample_groups_page), 1)
  else
    skip "group pane fits one page with these packs; paging not exercised"
  end
  set :sample_groups_page, 0
  reset_osc; drum_mon(['', 'kick_inst_groups'], 'kick', ['favorites'], cfg)
  check("tapping Favorites browses the favorites group", get(:kick_browse_group), :favorites)
  check("and lists the drum's favorites",
        without_arrows(parse_pairs(sent("/kick_inst_v"))).map(&:last), cfg['drums']['kick']['fav'])
end

section "group pane: each pack folder is marked with the custom icon, and only those" do
  # Open Stage Control draws "^name" in a label as that icon. A made-up pack
  # with a root folder and a subfolder, so this holds whatever is installed.
  saved_smp, saved_idx = get(:smp_path), $bandstand_index
  root = File.join(TMP, "samples-icon") + "/"
  FileUtils.mkdir_p(root + "t-mark")
  File.write(root + "t-mark/index.json", JSON.generate('folders' => {
    "" => { 'count' => 1, 'items' => [] }, "f" => { 'count' => 1, 'items' => [] } }))
  set :smp_path, root
  $bandstand_index = {}
  icon = " ^#{custom_icon}"
  pairs = sample_group_pairs
  check("the pack's folders end with the icon, after the label they always had",
        pairs.select { |_, v| v.start_with?("t-mark") },
        [["t-mark#{icon}", "t-mark"], ["t-mark: f#{icon}", "t-mark/f"]])
  check("Favorites and Sonic Pi's groups carry no such icon",
        pairs.reject { |_, v| v.start_with?("t-mark") }.select { |l, _| l.include?("^#{custom_icon}") }, [])
  reset_osc; set :sample_groups_page, 0
  init_osc_sample_groups
  check("the icon survives the trip to the UI",
        parse_pairs(sent("/sample_groups")).select { |_, v| v.start_with?("t-mark") }.map(&:first),
        ["t-mark#{icon}", "t-mark: f#{icon}"])
  set :smp_path, saved_smp; $bandstand_index = saved_idx

  # The session's three group switches left-align their rows and push that icon,
  # by its class, to the right edge. A bare "value i" rule would push the
  # Favorites heart and the page arrows there too, taking their text along.
  %w[kick snare cymbal].each do |d|
    css = session_css("#{d}_inst_groups")
    check("#{d}_inst_groups left-aligns its rows", css.include?("justify-content: flex-start"), true)
    check("#{d}_inst_groups right-aligns the custom icon, and no other",
          [css.include?("value i.fa-#{custom_icon} {"), css.include?("value i {")], [true, false])
  end
end

section "recording and sample panes: rows sit left, long sample labels still clip at both ends" do
  # A recording title cut at the right still reads from its start. A flat
  # folder's sample label is "<recording> 001 @ 0:02": cut at the right, rows of
  # one long-titled recording would all read the same. So the sample pane stays
  # centred and a spacer after the label takes the room of one that fits.
  %w[kick snare cymbal].each do |d|
    check("#{d}_inst_items left-aligns its rows", session_css("#{d}_inst_items").include?("justify-content: flex-start"), true)
    css = session_css("#{d}_inst")
    check("#{d}_inst stays centred, so an overflowing label clips at both ends",
          [css.include?("justify-content: center"), css.include?("flex-start")], [true, false])
    spacer = css[/value:before \{[^}]*\}/].to_s
    check("#{d}_inst has a spacer after the label that takes the spare room",
          %w[content: order:\ 1 flex-grow:\ 1].map { |s| spacer.include?(s) }, [true, true, true])
  end
end

section "instrument popups are see-through, so the tracks under them show" do
  # Each modal's css gives its container a class, and the theme sets the popup's
  # opacity by that class. The theme is plain page css: a :host(...) rule there
  # matches nothing, which is how this was once lost without anyone noticing.
  theme = File.read(ROOT + "osc_controller_theme.css")
  rule = theme[/^\.gh-modal-inst > \.popup \{[^}]*\}/].to_s
  opacity = rule[/opacity:\s*([\d.]+)/, 1].to_f
  check("the theme sets the popup's opacity by the plain class", opacity > 0 && opacity < 1, true)
  check("the theme has no :host(...) rule, which page css never matches",
        theme.gsub(%r{/\*.*?\*/}m, "").include?(":host("), false)
  modals = %w[kick snare cymbal bass chord solo].map { |i| "modal_#{i}_inst" }
  check("every instrument modal carries the class",
        modals.reject { |m| session_css(m).include?("class: gh-modal-inst") }, [])
end

section "pack indexes: a new pack shows on the next listing, a re-indexed one waits for a restart" do
  saved_smp, saved_idx = get(:smp_path), $bandstand_index
  root = File.join(TMP, "samples") + "/"
  FileUtils.mkdir_p(root)
  set :smp_path, root
  $bandstand_index = {}
  index_with = ->(folder) { JSON.generate('folders' => { folder => { 'count' => 1,
    'items' => [{ 'id' => 'a_1', 'label' => 'A', 'clips' => [["001 @ 0:01", "a_1_001_00-00-01.wav"]] }] } }) }
  check("before fetching: not listed", sample_group_pairs.map(&:last).include?("t-new/f"), false)
  # fetch_pack.py unpacks first and indexes last, and the group list can be
  # sent in between: bandstand.rb sends it every run, and so does Open.
  FileUtils.mkdir_p(root + "t-new")
  check("mid-fetch, folder but no index yet: not listed", sample_group_pairs.map(&:last).include?("t-new/f"), false)
  File.write(root + "t-new/index.json", '{"folders": {"f": {"cou')
  check("mid-fetch, index half-written: not listed, nothing raised",
        (sample_group_pairs.map(&:last).include?("t-new/f") rescue :raised), false)
  File.write(root + "t-new/index.json", index_with.("f"))
  check("after fetching: listed on the next run, no restart", sample_group_pairs.map(&:last).include?("t-new/f"), true)
  File.write(root + "t-new/index.json", index_with.("g"))
  check("re-indexed: the cached index is served until Sonic Pi restarts",
        sample_group_pairs.map(&:last).include?("t-new/f"), true)
  reload_sample_index
  check("reload_sample_index (what a restart does) picks up the new index",
        sample_group_pairs.map(&:last).include?("t-new/g"), true)
  set :smp_path, saved_smp; $bandstand_index = saved_idx
end

finish
