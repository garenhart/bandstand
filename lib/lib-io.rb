#######################
# lib-io.rb
# input/output library
# author: Garen H.
#######################

# configuration folder path
# config_path = get(:sp_path) + "live-impro\\sonic-pi-open-stage-control\\config\\" #path for config files

# eval_file ENV['HOME'] + '/dev/sonic-pi-projects/sonic-stage-lib/lib-defaults.rb' #include defaults library for ensuring default values
eval_file get(:lib_path) + 'lib-defaults.rb'

define :initJSON do |file_name|
    data = ensure_defaults(readJSON(file_name))
    report_missing_synths(data, file_name)
    return data
end

# Tells the tablet about each synth ensure_defaults had to swap, so a missing
# synth is a message rather than a different sound nobody can explain mid-set.
define :report_missing_synths do |data, file_name|
    %w[solo bass chord].each do |section|
        next unless data[section].key?('_missing_synth')
        asked = data[section]['_missing_synth']
        playing = data[section][inst_name_key(section)]
        text = "#{File.basename(file_name.to_s)}: no #{section} synth called #{asked.to_s.empty? ? '(none)' : asked}, playing #{playing}"
        puts text
        osc_ctrl "/NOTIFY", "triangle-exclamation", text
    end
end

# read from JSON file and return parsed hash
define :readJSON do |file_name|
    file = File.read(file_name) 
    return JSON.parse(file)
    # return  MultiJson.load(file) # this works as well
end

# Why a parsed JSON value cannot be opened as a Bandstand config, or nil if it
# can.
#
# The Open dialog lists every .json in the config folder and its `extension`
# is already *.json, so filtering cannot keep a stray file out. Without this
# check, opening one raised NoMethodError out of ensure_defaults inside the
# :osc_monitor live loop -- and in Sonic Pi that kills the thread, so every
# control stopped responding for the rest of the session.
#
# The check goes past the top-level skeleton to the fields the live loops read
# unguarded on every beat: tempo, the drum count and tempo_factor, each drum's
# sample, beats and range, and the bass and chord pattern and tonics. A file
# with the right sections but junk inside would not fail here in :osc_monitor
# at all -- it would fail later in a drum or cue loop, where nothing on the
# Open path can catch it and the loop simply stops sounding. Every config in
# config/ carries all of these, so the check rejects none of them.
define :config_problem do |data|
  return "not a JSON object" unless data.is_a?(Hash)
  missing = %w[solo bass chord drums].reject { |k| data[k].is_a?(Hash) }
  return "no #{missing.join(', ')} section" unless missing.empty?
  return "no tempo" unless data['tempo'].is_a?(Numeric)
  drums = data['drums']
  return "no drum count" unless drums['count'].is_a?(Integer)
  return "no drum tempo_factor" unless drums['tempo_factor'].is_a?(Numeric)
  %w[kick snare cymbal].each do |d|
    node = drums[d]
    return "no #{d} drum" unless node.is_a?(Hash)
    return "#{d} has no sample" unless node['sample'].is_a?(String)
    return "#{d} has no beats" unless node['beats'].is_a?(String)
    r = node['range']
    return "#{d} has no range" unless r.is_a?(Array) && r.length == 2
  end
  %w[bass chord].each do |sec|
    %w[pattern tonics].each do |k|
      return "#{sec} has no #{k}" unless data[sec][k].is_a?(Array)
    end
  end
  nil
end

# Loads a config chosen in the Open dialog, or returns nil and says why.
#
# Returning nil rather than raising is the point: the caller leaves the running
# arrangement exactly as it was. The reason goes to the tablet as a
# notification, since nobody is watching the Sonic Pi log mid-set.
#
# Catches StandardError rather than Exception, so Sonic Pi's own thread
# control is never swallowed. That still covers everything a bad file can
# raise: a missing or unreadable path, a directory, malformed JSON, and
# anything ensure_defaults trips over in a file that passed the shape check.
define :load_config do |file_name|
  name = File.basename(file_name.to_s)
  problem = nil
  begin
    data = readJSON(file_name)
    problem = config_problem(data)
    unless problem
      data = ensure_defaults(data)
      report_missing_synths(data, file_name)
      return data
    end
  rescue JSON::ParserError
    problem = "not valid JSON"
  rescue StandardError => e
    problem = "could not be read (#{e.class})"
  end
  puts "load_config: #{name}: #{problem}"
  # triangle-exclamation, not the alert-circle once planned: that name does
  # not exist in the Font Awesome 6 Open Stage Control ships, and would have
  # shown a blank icon.
  osc_ctrl "/NOTIFY", "triangle-exclamation", "#{name} is not a config: #{problem}"
  nil
end

# insert suffix into file name before extension
define :suffix_filename do |file_name, suffix|
    extension = File.extname(file_name)
    file_name.reverse.sub(extension.reverse, ("#{suffix}#{extension}").reverse).reverse
end

# save hash into JSON file
define :writeJSON_1 do |file_name, hash|
    File.write(file_name, JSON.pretty_generate(hash, indent: "    ")) 
end

# create unique name based on current date-time and save hash into it
define :write_JSON_2 do |file_name, hash|
    file_name_new = suffix_filename(file_name, DateTime.now.strftime("_%m-%d-%y-%k%M%S-%L"))
    # File.write(file_name_new, JSON.pretty_generate(hash, indent: "    "))
    File.write(file_name_new, JSON.pretty_generate(hash, array_nl: "")) # array_nl: "" puts array in one string, but still retains appropriate indentation which makes in worse
end

# generate a unique file name based on file_name
# by appending a suffix with next available number (at least 2 digits)
define :unique_filename do |file_name|
    dir       = File.dirname(file_name)
    extension = File.extname(file_name)
    base      = File.basename(file_name, extension)
    # strip a previously-appended numeric suffix (e.g. "_03") so re-saving a
    # generated file doesn't accumulate suffixes; only strip when something
    # remains, so names like "_01" or "_default" keep their leading underscore
    stripped = base.sub(/_\d+\z/, "")
    base = stripped unless stripped.empty?
    # final guard against a name that reduced to nothing (e.g. file was ".json")
    base = "untitled" if base.empty?
    file_name_new = File.join(dir, base + extension)
    i = 0
    while File.exist?(file_name_new)
        i += 1
        file_name_new = File.join(dir, "#{base}_#{i.to_s.rjust(2, '0')}#{extension}")
    end
    return file_name_new
end

# compact JSON: 2-space indented objects, single-line arrays
define :compact_json do |obj, indent=0|
    sp = "  " * indent
    if obj.is_a?(Hash)
      # Keys beginning with "_" are derived at load time (e.g. '_path', the
      # resolved absolute sample path) and are machine-specific -- strip them
      # so saved configs stay portable.
      obj = obj.reject { |k, _| k.to_s.start_with?("_") }
      return "{}" if obj.empty?
      entries = obj.map { |k, v| "#{sp}  #{k.to_json}: #{compact_json(v, indent + 1)}" }
      "{\n#{entries.join(",\n")}\n#{sp}}"
    elsif obj.is_a?(Array)
      obj.to_json.gsub(',', ', ')
    else
      obj.to_json
    end
end

# save hash into JSON file with unique name
# with error handling
# and return the name
define :write_unique_JSON do |file_name, hash|    
    file_name_new = unique_filename(file_name)
    # File.write(file_name_new, JSON.pretty_generate(hash, array_nl: "")) # array_nl: "" puts array in one string, but retains long indentation
    File.write(file_name_new, compact_json(hash))
    return file_name_only file_name_new
end

# return file name without path
define :file_name_only do |file_name|
    return File.basename(file_name)  
end
