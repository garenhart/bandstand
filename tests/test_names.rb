# Function names. Sonic Pi's `define` refuses a name its runtime already
# responds to ("A function called ... is already part of Sonic Pi's core API"),
# and that surface includes undocumented internals -- resolve_sample_path once
# collided. A name defined in two library files is worse: no error at all, the
# later file silently replaces the earlier function.
#
# Sonic Pi's names are taken from every `def` in its Ruby lib, which is a
# superset of what `define` actually rejects; a hit here means rename, or
# confirm by running the define in Sonic Pi.
require_relative "helper"

sources = Dir[ROOT + "lib/*.rb"] + [ROOT + "osc_monitor.rb", ROOT + "bandstand.rb"]
ours = Hash.new { |h, k| h[k] = [] }
sources.each do |f|
  File.read(f).scan(/^\s*define :([a-zA-Z_][a-zA-Z0-9_?!]*)/).flatten.each { |n| ours[n] << File.basename(f) }
end

section "no function is defined twice" do
  check("#{ours.length} names, each defined in one place", ours.select { |_, fs| fs.length > 1 }, {})
end

section "no function collides with Sonic Pi's own" do
  if File.directory?(SP_RUBY_LIB)
    sp = Dir[File.join(SP_RUBY_LIB, "**/*.rb")].flat_map { |f| File.read(f, encoding: "utf-8").scan(/^\s*def ([a-z_][a-zA-Z0-9_?!]*)/).flatten }.uniq
    check("Sonic Pi's names were found (#{sp.length})", sp.length > 500, true)
    check("the scan would catch the name that really collided", sp.include?("resolve_sample_path"), true)
    check("none of ours is among them", (ours.keys & sp).sort, [])
  else
    skip "Sonic Pi's Ruby lib not found at #{SP_RUBY_LIB}"
  end
end

finish
