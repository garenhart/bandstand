# Shared harness for the Ruby tests: runs Bandstand's lib/*.rb outside Sonic Pi.
#
# The libraries are plain Ruby written against Sonic Pi's API. This file stands
# in for the parts of that API the code reaches -- define, get/set, the sample
# listings, osc_send -- and loads the real library files on top. The tests
# therefore catch logic errors and crashes in the real code; they cannot catch
# timing or sound problems, which still need Sonic Pi and the tablet.
#
# Environment overrides:
#   SONIC_PI_APP   path to Sonic Pi.app (default /Applications/Sonic Pi.app)
#   BANDSTAND_SAMPLES  sample packs folder (default <repo>/samples/)
require 'json'
require 'tmpdir'
require 'fileutils'

ROOT = File.expand_path("..", __dir__) + "/"
SONIC_PI_APP = ENV["SONIC_PI_APP"] || "/Applications/Sonic Pi.app"
SP_SAMPLES = File.join(SONIC_PI_APP, "Contents/Resources/etc/samples")
SP_RUBY_LIB = File.join(SONIC_PI_APP, "Contents/Resources/app/server/ruby/lib")
unless File.directory?(SP_SAMPLES)
  abort "Sonic Pi's samples not found at #{SP_SAMPLES} -- set SONIC_PI_APP"
end

TMP = Dir.mktmpdir("bandstand-tests-")
at_exit { FileUtils.rm_rf(TMP) }

# --- Sonic Pi's time state --------------------------------------------------
$state = {}
def reset_state
  $state.clear
  smp = ENV["BANDSTAND_SAMPLES"] || ROOT + "samples/"
  smp += "/" unless smp.end_with?("/")
  $state.merge!(:lib_path => ROOT + "lib/", :smp_path => smp, :ss_path => ROOT,
                :ctrl_ip => "127.0.0.1", :ctrl_port => 7777,
                :anim_ip => "127.0.0.1", :anim_port => 8000)
end
reset_state
def get(k); $state[k]; end
def set(k, v); $state[k] = v; end

# Sonic Pi's define makes a function callable from everywhere.
def define(name, &blk); Object.send(:define_method, name, &blk); end

# The libraries are evaluated in a scope of their own. Evaluating them in
# TOPLEVEL_BINDING instead would share the test file's top-level locals with
# every library function that assigns the same name -- a test's `out` once
# became an Array because export_attributions assigns one.
def lib_scope; binding; end
LIB_SCOPE = lib_scope
def eval_file(p); eval(File.read(p), LIB_SCOPE, p); end
def use_debug(*); end

# --- Sonic Pi's sample listings ---------------------------------------------
# Built from Sonic Pi's own samples folder, grouped the way Sonic Pi groups
# them (the name up to the first "_"), so every real group is known.
BUILTIN = Dir.children(SP_SAMPLES)
             .reject { |f| f.start_with?(".") || f == "README.md" }
             .map { |f| File.basename(f, ".*") }
             .group_by { |n| n.split("_").first.to_sym }
             .transform_values(&:sort)

# sample_groups and sample_names return an SPVector ("ring"), NOT an Array.
# A ring has only the methods it defines -- no `<<`, no `reject` -- and calling
# anything else fails in Sonic Pi as "doesn't know a function called ...". A
# stub returning plain Arrays once let a `<<` on a ring through every test and
# onto the real machine, so this mimics the ring faithfully.
class FakeRing
  SUPPORTED = %i[to_a to_ary [] * & + - <=> == all? any? compact drop drop_last
                 each each_with_index empty? eql? filter first flatten flat_map
                 index join last length map max min reverse rotate choose sample
                 size shuffle sort uniq ring to_s take take_last butlast
                 repeat mirror reflect stretch pick inspect]
  def initialize(list); @vec = list.to_a.dup.freeze; end
  def to_a; @vec.dup; end
  alias to_ary to_a
  def map(&b); FakeRing.new(@vec.map(&b)); end
  def each(&b); @vec.each(&b); self; end
  def length; @vec.length; end
  alias size length
  def index(*a, &b); @vec.index(*a, &b); end
  def join(*a); @vec.join(*a); end
  def first(n = nil); n ? @vec.first(n) : @vec.first; end
  def last(n = nil); n ? @vec.last(n) : @vec.last; end
  def empty?; @vec.empty?; end
  def [](*idx); @vec[*idx]; end
  def +(o); FakeRing.new(@vec + o.to_a); end
  def ==(o); to_a == (o.respond_to?(:to_a) ? o.to_a : o); end
  def inspect; "(ring #{@vec.join(', ')})"; end
  def respond_to_missing?(m, p = false); SUPPORTED.include?(m) || super; end
  def method_missing(m, *a, &b)
    raise "Sonic Pi doesn't know a function called #{m}" unless SUPPORTED.include?(m)
    super
  end
end
def sample_groups; FakeRing.new(BUILTIN.keys); end
def sample_names(g)
  raise "Unknown sample group: #{g}" unless BUILTIN.key?(g.to_sym)
  FakeRing.new(BUILTIN[g.to_sym].map(&:to_sym))
end
def sample_buffer(p); Object.new.tap { |o| def o.onsets(s = 1); [0.0]; end }; end
def sample_free(*); end
def fx_names; []; end

# --- Sonic Pi's synth registry -------------------------------------------------
# The real one, from Sonic Pi's own source: synth_names lists exactly the synths
# that Sonic Pi has, and lib-synths registers custom synths into the very table
# Sonic Pi reads. SONIC_PI_HOME points the log it opens on load at TMP, away
# from ~/.sonic-pi.
ENV["SONIC_PI_HOME"] = TMP
FileUtils.mkdir_p(File.join(TMP, ".sonic-pi", "log"))
$LOAD_PATH.unshift SP_RUBY_LIB
require File.join(SP_RUBY_LIB, "sonicpi/synths/synthinfo")
def synth_names; FakeRing.new(SonicPi::Synths::BaseInfo.all_synths.sort); end
# Sonic Pi's load_synthdefs sends a folder to the audio server. Recorded here;
# $synthdef_failure makes it raise, as it does while the server reboots.
$synthdef_loads = []
$synthdef_failure = nil
def load_synthdefs(path)
  raise $synthdef_failure if $synthdef_failure
  $synthdef_loads << path
end

# --- OSC out: captured beneath osc_ctrl, so the real osc_ctrl runs ----------
$osc = []
def osc_send(ip, port, path, *a); $osc << [path, *a]; end
def reset_osc; $osc = []; end
def sent(path); m = $osc.reverse.find { |e| e[0] == path }; m && m[1]; end
def sent_all(path); m = $osc.reverse.find { |e| e[0] == path }; m && m[1..]; end
def sent_count(path); $osc.count { |e| e[0] == path }; end
# A pane payload back into [label, value] pairs, in order.
def parse_pairs(json)
  return [] if json.nil? || json.strip == "{}"
  o = JSON.parse(json)
  return o["labels"].zip(o["values"]) if o.is_a?(Hash) && o.key?("labels")
  o.to_a
end

# --- the libraries, in osc_monitor.rb's order (those the tests reach) -------
%w[lib-util lib-io lib-fav lib-sample lib-state lib-osc lib-mon lib-synths].each do |lib|
  eval_file ROOT + "lib/#{lib}.rb"
end

# --- reporting ---------------------------------------------------------------
$passes = 0; $fails = 0; $skips = 0
def check(label, got, want)
  ok = got == want
  ok ? $passes += 1 : $fails += 1
  printf("%s %-66s %s\n", ok ? "pass" : "FAIL", label,
         ok ? "" : "got #{got.inspect} want #{want.inspect}")
end
def skip(reason); $skips += 1; puts "skip #{reason}"; end
def section(title); puts "\n== #{title} =="; yield; end
def finish
  puts "\n#{$passes} passed, #{$fails} failed" + ($skips > 0 ? ", #{$skips} skipped" : "")
  exit($fails.zero? ? 0 : 1)
end

# Packs that are downloaded and indexed here; pack checks skip the rest.
def indexed_packs; installed_packs.to_a.select { |p| sample_index(p) }; end
