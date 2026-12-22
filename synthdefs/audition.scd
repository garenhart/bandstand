// Play the Tall Upright piano (tall_upright.scd) from a MIDI keyboard, with
// each of its settings on a slider.
//
// Open this file in the SuperCollider IDE, click anywhere inside the outer
// parentheses below and press Cmd-Return. A window opens: play.
//
// - A slider changes the next note you play; notes already sounding keep the
//   settings they started with. Rest the mouse on a slider to see what it does.
// - Velocity sets amp as Bandstand does, velocity / 127 * 2 * fader: with the
//   fader slider at 0.5, a note sounds as it will in Bandstand with that
//   instrument's fader at 0.5.
// - The sustain pedal (CC 64) works. Letting go of a key damps its note over
//   the damper time; the keys from F6 up have no dampers, as on a piano.
// - Reverb is Sonic Pi's, as a ["reverb", room, mix] entry in an instrument's
//   fx gives it. In Bandstand the piano has no reverb unless its fx add one.
// - Demo plays a short phrase, the same every time. Loop demo plays it over
//   and over, so you can move sliders as it plays, until you press it again
//   or All notes off.
// - CPU is the audio server's load. A note costs about twice what one of Sonic
//   Pi's :hollow notes does; watch it with the pedal down.
//
// When it sounds right, press Print settings and paste the table it prints in
// the Post window over the one in tall_upright.scd (or send it to Claude).
// Then rebuild the synths:
//   /Applications/SuperCollider.app/Contents/MacOS/sclang synthdefs/synths.scd
//
// Closing the window, or Cmd-period, stops it, and the audio server too if this
// file started it; run the file again to restart. A server already running is
// restarted if it has less synth memory than the 128 MB Sonic Pi gives its own:
// SuperCollider's default, 8 MB, holds only about 80 of these notes.
//
// SuperCollider 3.14.1 on macOS crashes ("SuperCollider quit unexpectedly")
// when the last window it has open is closed. So this file also opens a window
// you cannot see, which stays open until SuperCollider itself quits.
(
var here = thisProcess.nowExecutingPath.dirname;
var piano = (here +/+ "tall_upright.scd").load;
var settings = piano[\settings].copy;
var fader = 0.5, damper = 0.25, maxNotes = 96;
var notes = Array.newClear(128), sustained = Set.new, pedal = false, sounding = List.new;
var bus, group, reverb, win, sliders = (), cpuText, cpuWatch, demoPlayer, loopButton;
var down, up, setPedal, allOff, phrase, demo, stopDemo, printSettings, reset, start, cleanup;
var bootedHere = false;

down = { |num, vel|
	var synth;
	// A key struck again ends its last note quickly, so notes do not pile up.
	notes[num] !? { |old| old.set(\damper, 0.08, \gate, 0) };
	synth = Synth(\tall_upright_audition,
		[\note, num, \amp, vel / 127 * 2 * fader, \out, bus] ++ settings.asPairs, group);
	notes[num] = synth;
	sustained.remove(num);
	sounding.add(synth);
	synth.onFree { sounding.remove(synth); if (notes[num] === synth) { notes[num] = nil } };
	if (sounding.size > maxNotes) { sounding.removeAt(0).set(\damper, 0.1, \gate, 0) };
};

up = { |num|
	if (pedal) { sustained.add(num) } {
		notes[num] !? { |synth| synth.set(\damper, if (num >= 89) { 4 } { damper }, \gate, 0) };
		notes[num] = nil;
	}
};

setPedal = { |on|
	pedal = on;
	if (on.not) { sustained.copy.do { |num| up.(num) }; sustained.clear };
};

allOff = {
	pedal = false;
	sustained.clear;
	sounding.copy.do { |synth| synth.set(\damper, 0.1, \gate, 0) };
	notes.fill(nil);
};

// A short phrase, the same every time, to compare settings by. It waits
// between notes, so it runs inside a Routine.
phrase = {
	allOff.();
	setPedal.(true);
	down.(36, 85); 0.03.wait; down.(43, 70);
	0.6.wait;
	[60, 64, 67, 71].do { |n| down.(n, 62); 0.2.wait };
	0.8.wait;
	[76, 74, 72, 71, 74, 72].do { |n| down.(n, 72); 0.42.wait; up.(n) };
	[36, 43, 60, 64, 67, 71].do { |n| up.(n) };
	[84, 88, 91, 95].do { |n| down.(n, 55); 0.25.wait; up.(n) };
	2.wait;
	setPedal.(false);
	1.wait;
	[[36, 100], [48, 70], [60, 45], [72, 30]].do { |nv| down.(nv[0], nv[1]); 0.7.wait; up.(nv[0]) };
};

// Plays the phrase once, or again and again until stopped, with a rest between
// for its last notes to ring. Starting either stops the one already playing.
demo = { |again = false|
	stopDemo.();
	demoPlayer = Routine {
		phrase.();
		while { again } { 2.5.wait; phrase.() };
		demoPlayer = nil;
	}.play;
};

// Stops the demo where it is and lets go of its keys and the pedal, so what is
// sounding rings out as it would when a pianist lifts their hands.
stopDemo = {
	demoPlayer !? { |player|
		player.stop;
		demoPlayer = nil;
		setPedal.(false);
		notes.do { |synth, num| synth !? { up.(num) } };
	};
};

printSettings = {
	var table = piano[\table];
	"\n// Tall Upright settings: paste over the table in tall_upright.scd".postln;
	"var settings = [".postln;
	table.do { |row, i|
		("\t[\\" ++ row[0] ++ ", " ++ settings[row[0]].round(0.001) ++ ", " ++ row[2].asCompileString
			++ ", " ++ row[3].asCompileString ++ "]" ++ if (i < (table.size - 1)) { "," } { "" }).postln;
	};
	"];".postln;
};

reset = {
	settings = piano[\settings].copy;
	sliders.keysValuesDo { |k, ez| ez.value = settings[k] };
};

cleanup = {
	demoPlayer.stop;
	cpuWatch.stop;
	[\tallUprightOn, \tallUprightOff, \tallUprightPedal].do { |k| MIDIdef(k).free };
	group.free; reverb.free; bus.free;
	if (bootedHere) { s.quit };
	~tallUprightWindow = nil;
};

start = {
	SynthDef(\tall_upright_audition, {
		var p = (), note = \note.ir(60), amp = \amp.ir(0.5), env, snd;
		piano[\settings].keysValuesDo { |k, v| p[k] = k.ir(v) };
		env = EnvGen.kr(Env.asr(0, 1, \damper.kr(0.25), -4), \gate.kr(1), doneAction: 2);
		snd = piano[\voice].(p).(note.midicps, env, 0, amp);
		Out.ar(\out.ir(0), snd * (env * amp * piano[\gain]));
	}).add;
	// As Sonic Pi's :reverb: FreeVerb2 at mix, crossfaded with the dry sound at mix.
	SynthDef(\tall_upright_reverb, {
		var dry = In.ar(\in.ir(0), 2), mix = \mix.kr(0.3);
		var wet = FreeVerb2.ar(dry[0], dry[1], mix, \room.kr(0.7), \damp.kr(0.5));
		Out.ar(0, XFade2.ar(dry, wet, mix * 2 - 1) * \volume.kr(1));
	}).add;
	s.sync;
	bus = Bus.audio(s, 2);
	group = Group.new(s);
	reverb = Synth.after(group, \tall_upright_reverb, [\in, bus, \mix, 0.3, \room, 0.7]);

	MIDIClient.init;
	MIDIIn.connectAll;
	MIDIdef.noteOn(\tallUprightOn, { |vel, num| if (vel > 0) { down.(num, vel) } { up.(num) } });
	MIDIdef.noteOff(\tallUprightOff, { |vel, num| up.(num) });
	MIDIdef.cc(\tallUprightPedal, { |val| setPedal.(val >= 64) }, 64);

	{
		var row = { |label, spec, value, action, help|
			var ez = EZSlider(win, 600@22, label, spec, action, value, labelWidth: 110, numberWidth: 60);
			ez.sliderView.toolTip = help; ez.labelView.toolTip = help;
			ez
		};
		win = Window("Tall Upright", Rect(80, 80, 620, 660)).front;
		win.view.decorator = FlowLayout(win.view.bounds, 10@10, 4@6);
		StaticText(win, 600@20).string_("Play your MIDI keyboard. A slider changes the next note you play.");
		piano[\table].do { |r|
			sliders[r[0]] = row.(r[0].asString, ControlSpec(*r[2]), settings[r[0]],
				{ |ez| settings[r[0]] = ez.value }, r[3]);
		};
		StaticText(win, 600@20).string_("For listening here only, not part of the synth:");
		row.("fader", ControlSpec(0, 1), fader, { |ez| fader = ez.value },
			"The instrument's fader in Bandstand: amp = velocity / 127 * 2 * fader");
		row.("damper (s)", ControlSpec(0.05, 1, \exp), damper, { |ez| damper = ez.value },
			"How long a note takes to stop when you let go of its key");
		row.("reverb mix", ControlSpec(0, 1), 0.3, { |ez| reverb.set(\mix, ez.value) }, "Sonic Pi's reverb: mix");
		row.("reverb room", ControlSpec(0, 1), 0.7, { |ez| reverb.set(\room, ez.value) }, "Sonic Pi's reverb: room");
		row.("volume", ControlSpec(0, 2), 1, { |ez| reverb.set(\volume, ez.value) }, "Overall volume");
		Button(win, 115@28).states_([["Demo"]]).action_({ loopButton.value = 0; demo.() });
		loopButton = Button(win, 115@28)
			.states_([["Loop demo"], ["Stop demo", Color.black, Color.grey(0.75)]])
			.action_({ |b| if (b.value == 1) { demo.(true) } { stopDemo.() } });
		Button(win, 115@28).states_([["All notes off"]])
			.action_({ loopButton.value = 0; allOff.(); stopDemo.() });
		Button(win, 115@28).states_([["Print settings"]]).action_({ printSettings.() });
		Button(win, 115@28).states_([["Reset"]]).action_({ reset.() });
		cpuText = StaticText(win, 600@20);
		cpuWatch = Routine { loop {
			cpuText.string = "CPU " ++ s.avgCPU.round(0.1) ++ "%   peak " ++ s.peakCPU.round(0.1)
				++ "%   notes sounding " ++ sounding.size;
			0.5.wait
		} }.play(AppClock);
		win.onClose = cleanup;
		CmdPeriod.doOnce { if (win.isClosed.not) { win.close } };
		~tallUprightWindow = win;
	}.defer;
};

{
	// The window that keeps SuperCollider from crashing (see the top of the
	// file): fully transparent, and it cannot be closed.
	if (~tallUprightKeeper.isNil or: { ~tallUprightKeeper.isClosed }) {
		~tallUprightKeeper = Window("Tall Upright", Rect(0, 0, 160, 40)).alpha_(0).front;
		~tallUprightKeeper.userCanClose = false;
	};
	// Running the file again replaces the window it opened last time.
	~tallUprightWindow !? { |w| if (w.isClosed.not) { w.close; 2.wait } };
	if (s.serverRunning and: { s.options.memSize >= 131072 }) {
		s.waitForBoot(start);
	} {
		s.options.memSize = 131072;
		bootedHere = true;
		if (s.serverRunning) { s.quit(onComplete: { s.waitForBoot(start) }) } { s.waitForBoot(start) };
	};
}.fork(AppClock);
)
