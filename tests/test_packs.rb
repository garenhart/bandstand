# Every installed sample pack, checked by rules rather than counts, so a newly
# fetched pack is covered the moment it is indexed: grouping, files, credits,
# the pane rule, and the size of everything sent to the UI. Packs that are not
# downloaded are skipped (samples/ is not in git).
require_relative "helper"

UDP_CAP = 65_507

def page_bytes(pairs)
  pairs = uniquify_labels(pairs)
  (0...pane_pages(pairs.length)).map { |p| build_pane_values(pane_window(pairs, p)).bytesize }
end

packs = indexed_packs
skip "no sample packs installed -- fetch one with scripts/fetch_pack.py" if packs.empty?
worst = [0, "nothing"]

packs.each do |pack|
  idx = sample_index(pack)
  short = pack_name(pack)
  groups = sample_group_pairs.map(&:first)
  idx['folders'].each_key do |folder|
    sg = :"#{pack}/#{folder}"
    items = sample_items(sg)
    clips = sample_flat_clips(sg)
    n, recs = clips.length, items.length
    section "#{pack}/#{folder}: #{n} clips in #{recs} recordings" do
      check("listed in the group pane as \"#{short}: #{folder}\"", groups.include?("#{short}: #{folder} ^#{custom_icon}"), true)
      check("the index's count matches its clips", folder_clip_count(sg), n)
      check("no (ungrouped) recording -- the indexer knows its file names",
            items.any? { |i| i['label'] == "(ungrouped)" }, false)
      check("recording ids are unique", items.map { |i| i['id'] }.uniq.length, recs)
      check("every recording has a label", items.all? { |i| !i['label'].to_s.strip.empty? }, true)
      check("every clip is a real file", clips.reject { |_, r| File.exist?(get(:smp_path) + r) }.map(&:last).first(3), [])
      check("every clip maps back to its recording",
            items.all? { |i| sample_clips(sg, i['id']).all? { |_, r| item_of_ref(sg, r) == i['id'] } }, true)
      check("every recording has its credit file",
            items.reject { |i| attribution_path(sample_clips(sg, i['id']).first[1]) }.map { |i| i['id'] }.first(3), [])
      flat = n <= pane_flat_max || n <= recs * pane_flat_ratio
      check("pane rule: #{flat ? 'flat, two panes' : 'recording pane kept, three panes'}", folder_flat?(sg), flat)
      if flat
        b = page_bytes(clips)
        worst = [b.max, "#{pack}/#{folder} clip list"] if b.max > worst[0]
      else
        b = page_bytes(items.map { |i| [i['label'], i['id']] })
        worst = [b.max, "#{pack}/#{folder} recordings"] if b.max > worst[0]
        items.each do |i|
          cb = page_bytes(sample_clips(sg, i['id'])).max
          worst = [cb, "#{pack}/#{folder} clips of #{i['label']}"] if cb > worst[0]
        end
      end
    end
  end

  section "#{pack}: attribution export" do
    ref = sample_flat_clips(:"#{pack}/#{idx['folders'].keys.first}").first[1]
    cfg = { 'drums' => { 'kick' => { 'sample' => ref, 'fav' => [] },
                         'snare' => { 'sample' => 'sn_dub', 'fav' => [] },
                         'cymbal' => { 'sample' => 'drum_cymbal_closed', 'fav' => ['bd_haus'] } } }
    check("one recording credited", config_sample_credits(cfg).length, 1)
    name = export_attributions(cfg, File.join(TMP, "#{pack}_test.json"))
    check("the save notice gets the credit file's name", name, "#{pack}_test_attributions.txt")
    txt = File.read(File.join(TMP, name.to_s)) rescue nil
    check("the file is written beside the config", txt.nil?, false)
    info = parse_attribution(attribution_path(ref))
    check("headed by the pack's full name", txt.to_s.lines.any? { |l| l.strip == "#{pack_full_name(pack)}  (#{pack})" }, true)
    check("names the recording", txt.to_s.include?(info['title'].to_s), true)
    check("carries the pack's rights statement", txt.to_s.include?(pack_rights(pack).to_s.strip.lines.first.to_s.strip), true)
  end
end

section "nothing sent to the UI comes near a UDP datagram" do
  check("the group pane's pages stay small", page_bytes(sample_group_pairs).max < 8192, true)
  check("largest pack page (#{worst[1]}, #{worst[0]} bytes) is under 8 KB", worst[0] < 8192, true)
  check("and far under the #{UDP_CAP}-byte UDP limit", worst[0] < UDP_CAP, true)
end

section "a config with only built-in samples writes no credit file" do
  cfg = { 'drums' => %w[kick snare cymbal].map { |d| [d, { 'sample' => 'bd_tek', 'fav' => ['sn_dub'] }] }.to_h }
  check("no credits, no file", export_attributions(cfg, File.join(TMP, "plain.json")), nil)
  check("nothing written", File.exist?(File.join(TMP, "plain_attributions.txt")), false)
end

finish
