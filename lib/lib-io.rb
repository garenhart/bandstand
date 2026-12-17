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
    data = readJSON(file_name)
    return ensure_defaults(data)
end

# read from JSON file and return parsed hash
define :readJSON do |file_name|
    file = File.read(file_name) 
    return JSON.parse(file)
    # return  MultiJson.load(file) # this works as well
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
