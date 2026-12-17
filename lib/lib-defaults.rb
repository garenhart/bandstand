#######################
# lib-defaults.rb
# defaults library
# author: Garen H.
#######################

define :ensure_defaults do |data|
    default_adsr = [0.0, 1.0, 0.1, 0.9, 0.2, 0.9, 1.0, 0.0]
    default_fx = [["none", 0.9, 0.5], ["none", 0.9, 0.5]]

    [['solo'], ['bass'], ['chord'],
     ['drums', 'kick'], ['drums', 'snare'], ['drums', 'cymbal']].each do |path|
        node = path.reduce(data) { |h, k| h[k] }
        node['adsr'] ||= default_adsr.dup
        node['fx'] ||= default_fx.map(&:dup)
        # Resolve the sample reference once, here on the load path. play_drum
        # then reads '_path' with the same single hash lookup it previously
        # used for 'sample', so nothing is added to the audio thread.
        # Only the drum nodes carry 'sample'; solo/bass/chord are skipped.
        if node['sample']
            node['_path'] = cfg_sample_path(node['sample'])
            # Dice is a performance setting like random and reverse, so it is
            # saved with the arrangement. Its pool is derived, not saved: the
            # '_' prefix keeps the resolved paths out of the written config.
            node['dice'] = false if node['dice'].nil?
            node['_dice_paths'] = dice_paths_for(node)
        end
    end
    data
end


