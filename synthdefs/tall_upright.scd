// Tall Upright: a piano modelled on a very tall upright, close-miked. Its bass
// strings are long, so their partials stay nearly harmonic and ring for a long
// time; its overtones are dense, and the strings it does not strike ring along.
//
// synths.scd builds it with the settings below; audition.scd plays it from a
// MIDI keyboard with each setting on a slider. This file evaluates to
// (gain: level, settings: (name: value...), table: [[name, value, range, help]...],
//  voice: { |settings| { |freq, env, dur, amp| [left, right] } }).
// A setting may be a number or a control, so both use the same code.
//
// What it models, all set once when the note starts:
// - The strings: 48 partials, stretched sharp by the string's stiffness (more
//   in the treble, very little in the long bass strings). Each partial's ring
//   time falls with its frequency, and the whole note's with its register.
// - The hammer: an impulse through a low-pass filter. Its cutoff rises with
//   the register and with amp, so harder notes are brighter, as on a piano.
//   Where it strikes the string thins out every 8th or so partial, and the
//   soundboard radiates the lowest frequencies weakly: two more filters.
// - The aftersound: the second, slower stage of a piano note's decay. The
//   unison strings are a cent or so apart and drift out of phase, so the first
//   16 partials have a quieter, longer-ringing copy a little sharp of them.
// - Sympathetic strings: the strings whose own partials fall on this note's
//   (an octave, a twelfth, two octaves... above and below) are driven by it and
//   ring on, slightly out of tune with it, as with the sustain pedal down.
// - The action: a knock from the case and keybed, and the felt meeting the
//   string, both louder for harder notes.
// - Stereo: bass to the left and treble to the right, as a pianist hears it;
//   the aftersound and sympathetic strings sit wider, on the other side.
(
// Each setting: its name, its value, the range audition.scd's slider covers,
// and what it does (audition.scd shows this when the mouse rests on a slider).
var settings = [
	[\bright,      0.25, [0.25, 4, \exp], "How far up the spectrum the hammer reaches"],
	[\velBright,   0.5,  [0, 1],          "How much harder playing brightens the tone (0 = not at all)"],
	[\ring,        0.5,  [0.25, 4, \exp], "How long the strings ring"],
	[\highDamp,    3,    [0.1, 4, \exp],  "How much faster the upper partials die than the lower ones"],
	[\stiffness,   1,    [0, 4],          "How far the partials stretch sharp (0 = exactly harmonic)"],
	[\strike,      1,    [0.5, 1.5],      "Where the hammer strikes: moves the thin spots in the spectrum"],
	[\radiation,   70,   [20, 250, \exp], "Hz below which the soundboard radiates less: lower = fuller bass"],
	[\afterLevel,  0.25, [0, 0.5],        "Level of the aftersound, the slow second stage of the decay"],
	[\afterRing,   7,    [1, 8],          "How much longer the aftersound rings than the first stage"],
	[\detune,      1,    [0, 5],          "Cents between the unison strings: the slow beating in the sustain"],
	[\sympathetic, 0.25, [0, 1],          "How strongly the undamped strings ring along"],
	[\knock,       0.6,  [0, 3],          "The knock of the action and keybed"],
	[\felt,        0.5,  [0, 1],          "The felt meeting the string"],
	[\spread,      0.45, [0, 1],          "Stereo width across the keyboard"]
];
(
// The level, set so the first half second of a note matches the average of
// Sonic Pi's :piano, :pluck and :hollow and of :cheap_piano, at amp 0.5 and 1.
// Its long sustain then sits a little above theirs. Set it again whenever the
// settings change, since they change how loud the piano is.
gain: 0.21,
settings: Event.newFrom(settings.collect { |s| [s[0], s[1]] }.flatten(1)),
table: settings,
voice: { |p|
	{ |freq, env, dur, amp|
		var nStrings = 48, nAfter = 16, ns = (1..48);
		var above = [12, 19, 24, 28, 31, 36];  // strings above whose pitch is one of this note's partials
		var below = [[12, 2], [19, 3], [24, 4]];  // strings below, and which of their partials it is
		var midi = freq.cpsmidi, reg = (midi - 21) / 87;
		var hard = (amp / 0.5).clip(0.2, 3).pow(p[\velBright]);
		// Stiffness: partial n sounds at about n * (1 + B n^2 / 2) times the
		// fundamental, B rising from almost nothing in the long bass strings.
		var halfB = p[\stiffness] * 1e-5 * exp(0.0761 * (midi - 21));
		// Ring times: partial n rings ringScale / (1 + damp * n^2) seconds. A
		// note's losses rise with its register (b1) and a partial's with the
		// square of its frequency (b3).
		var b1 = 0.18 * exp(0.032 * (midi - 21));
		var damp = p[\highDamp] * 3.5e-7 * freq.squared / b1;
		var ringScale = p[\ring] * 6.91 / b1;
		var ratios, audible, rings, hammer, strike, strings, aftersound;
		var symRatios, symLoss, symAmps, sym, knock, felt, pos, layers;

		ratios = ns.collect { |n| halfB.madd(n.cubed, n) };
		audible = ratios.collect { |r| r < (18000 / freq) };
		rings = ns.collect { |n| damp.madd(n.squared, 1).reciprocal };

		// The hammer: its felt is a low-pass filter, brighter for harder notes.
		// Striking a point a fraction of the way along the string thins out the
		// partials at multiples of 1 / that fraction: a comb filter does the
		// same. The soundboard radiates the lowest frequencies weakly: a gentle
		// high-pass filter.
		hammer = LPF.ar(Impulse.ar(0), (p[\bright] * (500 + (1500 * hard.pow(1.5))) * (freq / 130.81).sqrt).min(20000));
		strike = p[\strike] * (0.12 - (0.04 * reg));
		hammer = hammer - DelayC.ar(hammer, 0.01, strike / freq);
		hammer = LeakDC.ar(hammer, 1 - (2pi * p[\radiation] / SampleRate.ir));
		// Fewer partials fit under 18 kHz the higher the note, and they die
		// sooner: without this the top octave would be 25 dB quieter than the
		// middle. A piano is voiced to sound even, so the level follows.
		hammer = hammer * ((0.18 * (midi - 60)) + (0.0072 * (midi - 60).max(0).squared)).min(17).dbamp;

		strings = Klank.ar(`[ratios, audible, rings], hammer, freq, 0, ringScale) * (1 - p[\afterLevel]);
		aftersound = Klank.ar(`[ratios.keep(nAfter), audible.keep(nAfter), rings.keep(nAfter)], hammer,
			freq * (Rand(0.5, 1.5) * p[\detune] / 100).midiratio, 0, ringScale * p[\afterRing]) * p[\afterLevel];

		// Sympathetic strings, driven by this note's strings. Each is scaled so a
		// partial exactly on its pitch drives it to the same level, however long
		// it rings (a resonator's gain on its pitch grows with its ring time).
		symRatios = above.collect { |k| k.midiratio }
			++ below.collect { |kn| var c = kn[1] / kn[0].midiratio; halfB.madd(c * kn[1].squared * exp(-0.0761 * kn[0]), c) };
		symLoss = (above.collect { |k| [k.midiratio, k] } ++ below.collect { |kn| [kn[1] / kn[0].midiratio, kn[0].neg] })
			.collect { |rk| damp.madd(rk[0].squared, exp(0.032 * rk[1])) };
		symAmps = symLoss * (p[\sympathetic] * 13.82 / (ringScale * SampleRate.ir))
			* (above.collect { |k| freq <= (4186.01 / k.midiratio) } ++ below.collect { |kn| freq >= (27.5 * kn[0].midiratio) });
		sym = Klank.ar(`[symRatios, symAmps, symLoss.collect(_.reciprocal)], strings, freq, 0, ringScale);

		knock = Klank.ar(`[[70, 135, 230, 410], [1, 0.6, 0.35, 0.2], [0.09, 0.07, 0.05, 0.03]], Impulse.ar(0))
			* (p[\knock] * hard.pow(1.5));
		felt = BPF.ar(WhiteNoise.ar, (1800 + (1500 * hard)).min(16000), 1.2) * Env.perc(0.0005, 0.012).ar
			* (p[\felt] * hard.squared);

		DetectSilence.ar(strings + aftersound + sym, 0.0003, 0.5, doneAction: 2);
		pos = (reg * 2 - 1) * p[\spread];
		layers = p[\layers] ? #[1, 1, 1, 1];  // for offline tests: mute a layer with 0
		(Pan2.ar(strings, pos) * layers[0]) + (Pan2.ar(aftersound, pos * -0.5) * layers[1])
			+ (Pan2.ar(sym, pos.neg) * layers[2]) + (Pan2.ar(knock + felt, pos) * layers[3])
	}
}
)
)
