// Bandstand's custom synths: SuperCollider designs that Sonic Pi plays exactly
// like its built-in synths.
//
// Build -- writes compiled/*.scsyndef and synths.json beside this file:
//
//   /Applications/SuperCollider.app/Contents/MacOS/sclang synthdefs/synths.scd
//
// (or open it in the SuperCollider IDE and evaluate it). Commit what it writes:
// Sonic Pi loads the compiled files, so playing them needs no SuperCollider.
// At startup lib/lib-synths.rb loads compiled/ into Sonic Pi's audio server
// and enters every synth listed in synths.json in Sonic Pi's synth registry.
// From then on each is a synth like :piano or :fm -- in every synth dropdown,
// played by the same use_synth/play/synth calls, its ADSR scaled to the BPM.
//
// LICENCE: GPL-3.0, see LICENSE in this folder. Every voice but tall_upright is
// adapted from SCLOrkSynths (https://github.com/SCLOrkHub/SCLOrkSynths,
// GPL-3.0); each one names its original author and file. tall_upright was made
// for Bandstand and lives in tall_upright.scd, which audition.scd also plays
// from a MIDI keyboard. Modified for Bandstand, December 2026:
//
// - One interface for all of them, Sonic Pi's own: note (a MIDI number), amp,
//   pan, attack/decay/sustain/release with their levels, env_curve, out_bus.
//   Each original's other controls became constants at their defaults.
// - Sonic Pi's shaped ADSR replaces each original amplitude envelope, and
//   frees the synth when it ends. Envelopes held open by a gate are gone:
//   Sonic Pi never releases a gate, so those notes would never end.
// - Limiter and CompanderD are gone. Each looks 10 ms ahead, which delays the
//   whole note by 10 ms against Sonic Pi's drums. A compressor keeps its
//   setting where the sound depends on it, without the look-ahead. Each
//   voice's level is set instead by its gain, measured against Sonic Pi's own
//   synths at the same notes.
// - Built-in reverbs are gone: the envelope ends the synth, which would cut a
//   reverb tail off mid-ring. Bandstand's fx chain supplies reverb.
// - note is read once, when the note starts. Bandstand never slides a note,
//   and the pitch-dependent setup in some voices then runs once per note
//   instead of continuously.
// - Resonator partials above 18 kHz are muted, so high notes cannot alias.
//
// Every SynthDef is named "bandstand-<name>". Its controls and their defaults
// go into synths.json, which is where Sonic Pi's registry entries get their
// defaults -- so the two cannot disagree.
(
var here = thisProcess.nowExecutingPath.dirname;
var compiledDir = here +/+ "compiled";
var piano = (here +/+ "tall_upright.scd").load;
var entries = List.new;

// Sonic Pi's shaped ADSR, as built in Sonic Pi's own beep.scd: a raw envelope
// array, so env_curve stays a control (Env would fix the shape at compile
// time). 1 = linear, 2 = exponential, 3 = sine, 4 = welch, 6 = squared,
// 7 = cubed -- the values Sonic Pi documents for env_curve.
var shapedAdsr = { |attack, decay, sustain, release, attack_level, decay_level, sustain_level, env_curve|
	[0, 4, -99, -99,
		attack_level, attack, env_curve, 0,
		decay_level, decay, env_curve, 0,
		sustain_level, sustain, env_curve, 0,
		0, release, env_curve, 0];
};

// 1 for a partial a resonator may sound, 0 for one above 18 kHz.
var audible = { |freqs| freqs < 18000 };

var json = { |s| "\"" ++ s.asString.replace("\\", "\\\\").replace("\"", "\\\"") ++ "\"" };

// One synth: Sonic Pi's interface around voice, a function
// { |freq, env, dur, amp| ... } that returns one channel, which pan places, or
// two (left, right), which pan balances as Sonic Pi does a stereo sample. env
// is the ADSR envelope (0..1, already applied to the output -- a voice uses it
// only to shape something else, such as a filter), dur the note's ADSR length
// in seconds, amp the opt (already applied too; a piano strikes harder with
// it). gain sets the level at amp: 1 to match Sonic Pi's built-in synths.
var synth = { |name, title, role, credit, source, gain, doc, voice|
	var def = SynthDef(("bandstand-" ++ name).asSymbol, {
		var note = \note.ir(52);
		var amp = \amp.kr(1), pan = \pan.kr(0);
		var attack = \attack.kr(0), decay = \decay.kr(0), sustain = \sustain.kr(0), release = \release.kr(1);
		var attack_level = \attack_level.kr(1), decay_level = \decay_level.kr(-1), sustain_level = \sustain_level.kr(1);
		var env_curve = \env_curve.kr(1), out_bus = \out_bus.kr(0);
		var env, snd;
		// decay_level -1 means "the same as sustain_level", as in Sonic Pi.
		decay_level = Select.kr(decay_level |==| -1, [decay_level, sustain_level]);
		env = EnvGen.kr(shapedAdsr.(attack, decay, sustain, release,
			attack_level, decay_level, sustain_level, env_curve), doneAction: 2);
		snd = voice.(note.midicps, env, attack + decay + sustain + release, amp);
		Out.ar(out_bus, if (snd.size == 2) {
			Balance2.ar(snd[0], snd[1], pan, amp * env * gain)
		} {
			Pan2.ar(snd * env * gain, pan, amp)
		});
	});
	def.writeDefFile(compiledDir);
	entries.add("    {\"name\": %, \"title\": %, \"role\": %, \"credit\": %, \"source\": %, \"doc\": %,\n     \"args\": {%}}".format(
		json.(name), json.(title), json.(role), json.(credit),
		json.(if (source.beginsWith("synthdefs/")) { source } { "SCLOrkSynths/SynthDefs/" ++ source }), json.(doc),
		def.allControlNames.reject { |c| c.name == \out_bus }
			.collect { |c| json.(c.name) ++ ": " ++ c.defaultValue.asFloat }.join(", ")
	));
};

// Language-side random choices (moog_bass's chorus delays) are fixed at build
// time: seed them, so rebuilding writes identical files.
thisThread.randSeed = 1;
File.mkdir(compiledDir);
(compiledDir +/+ "*.scsyndef").pathMatch.do { |f| File.delete(f) };

// ---------------------------------------------------------------- bass

// bass/moogBass.scd -- Nick Collins, from Mitchell Sigman's Steal This Sound
// (2011); modified by Bruno Ruviaro. Its filter envelope rose and fell with
// the gate; it now rises over the same 0.2 s from the start of the note.
synth.(\moog_bass, "Moog Bass", \bass, "Nick Collins", "bass/moogBass.scd", 0.68,
	"Three detuned saws through a Moog ladder filter, thickened by chorus.",
	{ |freq|
		var osc, filterenv, filter, snd, chorus;
		osc = Mix(VarSaw.ar(freq * [1.0, 1.001, 2.0], Rand(0.0, 1.0) ! 3, Rand(0.5, 0.75) ! 3, 0.5));
		filterenv = EnvGen.kr(Env([0, 1], [0.2]));
		filter = MoogFF.ar(osc, 1000 * (1.0 + (0.5 * filterenv)), 2.0);
		snd = (0.7 * filter) + (0.3 * filter.distort);
		chorus = Mix.fill(7, {
			var maxdelaytime = rrand(0.005, 0.02);
			DelayC.ar(snd, maxdelaytime, LFNoise1.kr(Rand(4.5, 10.5), 0.25 * maxdelaytime, 0.75 * maxdelaytime))
		});
		snd + (chorus * 0.7)
	});

// bass/fmBass.scd -- Josh Mitchell. Its modulator envelope spans fractions of
// the note, as before; the note is now the ADSR's length instead of att + rel.
// The carrier keeps its own percussive decay over the note.
synth.(\fm_bass, "FM Bass", \bass, "Josh Mitchell", "bass/fmBass.scd", 0.75,
	"Sine FM with a feedback modulator and a sub an octave down: a bright attack that settles.",
	{ |freq, env, dur|
		var modulator, carrier;
		modulator = SinOscFB.ar(freq * 1.51, 0.4, Env.perc(0.05 * dur, 0.7 * dur, 500, -3).ar);
		carrier = SinOsc.ar(freq + modulator) + SinOsc.ar(freq / 2, 0, 0.75);
		carrier * Env.perc(0.0005, dur, 1, -3).ar
	});

// bass/ksBass.scd -- Josh Mitchell. Karplus-Strong string; its CompanderD is
// now a Compander with the same settings and no look-ahead delay. CombN
// outputs only the delayed signal, so the original sounded one period late
// (24 ms at E1); adding the pluck itself, as Karplus-Strong does, starts the
// note at once. Its one-sided pluck also left a DC offset, which LeakDC
// removes.
synth.(\pluck_bass, "Pluck Bass", \bass, "Josh Mitchell", "bass/ksBass.scd", 1.8,
	"A plucked Karplus-Strong string, its filter following its own loudness.",
	{ |freq|
		var total, exciter, snd;
		total = (0.5 + 1 + 0.5 + 1) * freq;
		exciter = Env([0, 1, 1, 0, 0], [0.5, 1, 0.5, 1] / total).ar;
		snd = LeakDC.ar(exciter + CombN.ar(exciter, 0.06, 1 / freq, 1.5));
		snd = RLPF.ar(snd, LinExp.ar(Amplitude.ar(snd), 0, 1, 250, 5000), 0.35);
		snd = Compander.ar(snd, snd, 0.4, 1, 1 / 2.5, 0.01, 0.01);
		DetectSilence.ar(snd, doneAction: 2);
		snd
	});

// ---------------------------------------------------------------- keys

// keyboards/everythingRhodes.scd -- Nick Collins, from Steal This Sound;
// modified by Josh Mitchell and Bruno Ruviaro. Its note envelope stays inside
// the voice: it still closes the filter and fades the note over 3 s, as a
// struck tine does, however long the ADSR holds.
synth.(\e_piano, "E Piano", \keys, "Nick Collins", "keyboards/everythingRhodes.scd", 1.15,
	"An electric piano from two pulse waves, darkening as each note fades.",
	{ |freq|
		var bright, snd;
		bright = Env.perc(0.001, 3).kr;
		snd = Pulse.ar(freq * [1, 2.pow(33.5 / 12)], [0.2, 0.1], [0.7, 0.3]);
		snd = BLowPass4.ar(snd, ((2000 * bright) + (2 * freq)).min(18000), 0.5);
		Mix.ar(snd) * bright
	});

// keyboards/cheapPiano1.scd -- after jeff (2008) and an older example by James
// McCartney, via SynthDefPool; modified by Josh Mitchell and Bruno Ruviaro.
// Its amp also set the hammer's tone and the strings' ring time, so amp 1
// would ring for 50 s: those stay at the original's default (0.1), and amp now
// sets only the level. Its 1 s fade, the note length its patterns set, is
// gone: the strings now ring out under the ADSR. Like pluck_bass it sounded
// one period late, and like it now hears the hammer at once.
synth.(\cheap_piano, "Cheap Piano", \keys, "jeff and James McCartney", "keyboards/cheapPiano1.scd", 2.6,
	"A hammered piano from three slightly detuned comb-filter strings.",
	{ |freq|
		var level = 0.1, tonefreq = 2000, delay, hammer, snd;
		delay = 1 / (freq * [2.pow(-0.04 / 12), 1, 2.pow(0.03 / 12)]);
		hammer = Decay2.ar(Impulse.ar(0.001), 0.008, 0.04,
			LFNoise2.ar(level.linlin(0, 1, tonefreq, 2 * tonefreq), 0.25));
		snd = Mix.ar(hammer + CombL.ar(hammer, delay, delay, 50 * level));
		HPF.ar(snd, 50)
	});

// keyboards/harpsichord2.scd -- Zé Craum; modified by Bruno Ruviaro and Josh
// Mitchell. Each pluck catches a slice of pink noise whose average is not
// zero, and the string loop holds on to it: LeakDC removes that offset. It
// also got about 3.5 dB quieter per octave up, and its level now rises by as
// much.
synth.(\harpsichord, "Harpsichord", \keys, "Zé Craum", "keyboards/harpsichord2.scd", 45,
	"Two plucked strings an octave apart.",
	{ |freq|
		var exciter = PinkNoise.ar(0.1);
		var snd = Pluck.ar(exciter, 1, 1 / freq, 1 / freq, 5, 0.1, 0.6)
			+ Pluck.ar(exciter, 1, 1 / (2 * freq), 1 / (2 * freq), 5, 0.1, 0.4);
		snd = LeakDC.ar(snd);
		DetectSilence.ar(snd, doneAction: 2);
		snd * (freq / 261.63).pow(0.55)
	});

// organ/organReed.scd -- Nathan Ho; modified by Bruno Ruviaro and Josh
// Mitchell. Its resonance swept with its gated envelope; it now sweeps with
// the ADSR. Its per-note detune of 2 ** +-0.04 was in octaves -- up to 48 cents,
// a quarter tone, which puts chords out of tune; this restores Nathan Ho's
// original (sccode.org/1-51m): -3 to +5 cents, drawn once per note.
synth.(\reed_organ, "Reed Organ", \keys, "Nathan Ho", "organ/organReed.scd", 10,
	"A buzzing reed organ, its resonance opening with the note.",
	{ |freq, env|
		var snd;
		snd = Pulse.ar(Rand(-0.03, 0.05).midiratio * freq, LFNoise1.kr(0.06, 0.1).range(0, 1), 0.0625);
		snd = Latch.ar(snd, Impulse.ar(36000));
		snd = snd * LFNoise2.kr(5).range(0.95, 1);
		snd = snd + BPF.ar(snd, env.linexp(0, 1, 2442 * 0.82, 2442), 0.3);
		BHiShelf.ar(snd, 1200, 1, 1)
	});

// A very tall upright piano, modelled: see tall_upright.scd.
synth.(\tall_upright, "Tall Upright", \keys, "Bandstand", "synthdefs/tall_upright.scd", piano[\gain],
	"A very tall upright piano, close-miked: long bass strings, long sustain and dense overtones.",
	piano[\voice].(piano[\settings]));

// ---------------------------------------------------------------- pads

// pads/apadMH.scd -- Mike Hairston, via SynthDefPool; modified by Bruno
// Ruviaro and Josh Mitchell. The original's 0.5 amp also set how hard
// .distort bites, so it stays. Its FreeVerb is gone (see the top of the file).
synth.(\soft_pad, "Soft Pad", \pad, "Mike Hairston", "pads/apadMH.scd", 1.45,
	"Two sines, one with vibrato, gently distorted, with a wandering tremolo.",
	{ |freq|
		var vibrato = SinOsc.kr(4).range(freq * (1 - 0.015), freq * (1 + 0.015));
		var tremolo = LFNoise2.kr(1).range(0.2, 1) * SinOsc.kr(5).range(0.5, 1);
		Mix.ar(SinOsc.ar([freq, vibrato], 0, tremolo * 0.5).distort)
	});

// strings/prophet5pwmStrings.scd -- Nick Collins, from Steal This Sound;
// modified by Bruno Ruviaro.
synth.(\pwm_strings, "PWM Strings", \pad, "Nick Collins", "strings/prophet5pwmStrings.scd", 1.1,
	"Prophet-5 style strings: two pulse waves with fast width modulation.",
	{ |freq|
		var lfo = LFTri.kr(10 * [1, 1.01], Rand(0, 2.0) ! 2);
		var pulse = Pulse.ar(freq * [1, 1.01], lfo * 0.5 + 0.5);
		Mix(RLPF.ar(pulse, 12000, 0.5)) * 0.5
	});

// ---------------------------------------------------------------- leads

// strings/violin.scd -- nicolaariutti; modified by Bruno Ruviaro and Josh
// Mitchell. The bow's scratch and the vibrato's delay keep their original
// timings (0.1 s attack, 0.1 s decay) instead of following the ADSR. Its
// bridge filters made it about 4 dB louder per octave above middle C; the
// level now falls by as much, so a melody does not jump out as it climbs.
synth.(\violin, "Violin", \lead, "nicolaariutti", "strings/violin.scd", 0.64,
	"A bowed string: pulse-width movement, a scratchy attack, then vibrato.",
	{ |freq|
		var att = 0.1, dec = 0.1, scratch, pitch, pwm, snd;
		scratch = 1.015 + Env.perc(att, dec * 1.25, 0.15).kr;
		pitch = Vibrato.kr(freq, 4.6, 0.02, att + dec, 0.15, 0.25, 0.05);
		pwm = SinOsc.kr(5, Rand(0.0, 1.0)).range(0.7, 0.8) * LFNoise2.kr(2).range(0.2, 0.8);
		snd = VarSaw.ar(Lag.kr(pitch) * LFPulse.ar(freq * 1.5).range(1 / scratch, scratch), 0, pwm);
		snd = (snd * 0.7) + BPF.ar(snd, 2500, 2, 2);
		(snd + HPF.ar(snd, 5000)) * (freq / 261.63).pow(-0.6).min(1)
	});

// keyboards/cs80leadMH.scd -- Mike Hairston, after a tutorial by meastempo;
// modified by Bruno Ruviaro and Josh Mitchell. Its filter envelope had the
// shape of its amplitude envelope, so the filter now follows the ADSR.
synth.(\cs80_lead, "CS-80 Lead", \lead, "Mike Hairston", "keyboards/cs80leadMH.scd", 1.5,
	"The Blade Runner lead: detuned saws that glide up into each note, with vibrato.",
	{ |freq, env|
		var vib = SinOsc.kr(4).range(1 / 1.015, 1.015);
		var pitch = Line.kr(freq * 0.8, freq, 0.15) * vib;
		var snd = Mix.ar(Saw.ar([pitch, pitch * 1.002], 0.5));
		LPF.ar(snd, (max(env * pitch * 12, 200) + 100).min(18000))
	});

// guitar/modalElectricGuitar.scd -- Josh Mitchell. Its muting envelope
// (which let the string ring out at its defaults) is gone: the ADSR ends it.
synth.(\electric_guitar, "Electric Guitar", \lead, "Josh Mitchell", "guitar/modalElectricGuitar.scd", 6.8,
	"A clean electric guitar: a modelled stiff string heard through a pickup.",
	{ |freq|
		var rel = 5, decayCoef = 0.125, dampCoef = 0.0002, pickPos = 0.414, openFreq = 82.5,
			pickupPos = 0.17, pickupWidth = 0.75, resFreq = 4000, rq = 0.5, toneFreq = 3250;
		var constant, freqArray, ampArray, decArray, snd;
		constant = pickupWidth / 25.5 * pi / 2 / openFreq;
		freqArray = Array.fill(50, { |i| (i + 1) * sqrt(1 + ((i + 1).pow(2) * 0.00001)) });
		freqArray = freqArray / freqArray[0];
		decArray = Array.fill(50, { |i|
			exp((-1 * i) / ((1 / decayCoef) + ((dampCoef / 10) * freq.pow(2)) + (dampCoef * freqArray[i].pow(2))))
		});
		decArray = decArray / decArray[0];
		freqArray = freqArray * freq;
		ampArray = Array.fill(50, { |i|
			((1 - ((freqArray[i] - 19000) / 1000).tanh) / 2) *
			sin(((i + 1) * pi) * pickPos) *
			(sin(pi * pickupPos * freqArray[i] / openFreq) *
				((sin(constant * freqArray[i]) / (constant * freqArray[i])) - cos(constant * freqArray[i]))
			) / (freqArray[i].pow(2))
		});
		ampArray = ampArray * 2 / (constant.pow(2));
		snd = Klank.ar(`[freqArray, ampArray, decArray], Impulse.ar(0) * 0.1, decayscale: rel);
		snd = RLPF.ar(snd, resFreq, rq);
		snd = LPF.ar(snd, toneFreq);
		DetectSilence.ar(snd, doneAction: 2);
		snd
	});

// ---------------------------------------------------------------- mallets

// percussion/modalMarimba.scd -- Josh Mitchell, with beam-mode maths from
// Nathan Ho. It got about 7 dB quieter with every octave up; its level now
// rises by as much, so a chord sounds even across the keyboard.
synth.(\marimba, "Marimba", \mallet, "Josh Mitchell", "percussion/modalMarimba.scd", 0.94,
	"A struck wooden bar, modelled from the vibration modes of a beam.",
	{ |freq|
		var decCoef = 2, position = 0.414, ampSlope = 3;
		var freqarray, amparray, decarray, mallet, snd;
		freqarray = Array.fill(30, { |i| i + 1.5 });
		freqarray[0] = 1.50561873;
		freqarray[1] = 2.49975267;
		freqarray = freqarray / 1.50561873;
		amparray = Array.fill(30, { |i| sin(((i + 1) * pi) * position) * (ampSlope * freqarray[i].log2).dbamp });
		decarray = Array.fill(30, { |i| exp(-1 * i * decCoef) });
		mallet = Decay2.ar(Impulse.ar(0), 0.001, 0.1, 0.1);
		snd = Klank.ar(`[freqarray, amparray * audible.(freqarray * freq), decarray], mallet, freq, 0, 0.5);
		DetectSilence.ar(snd, doneAction: 2);
		snd * (freq / 261.63).pow(1.1)
	});

// percussion/steelDrum.scd -- Josh Mitchell.
synth.(\steel_drum, "Steel Drum", \mallet, "Josh Mitchell", "percussion/steelDrum.scd", 1.15,
	"A steel pan: a fundamental and octave that bloom, over metallic resonances.",
	{ |freq|
		var att = 0.01, dec = 1.5, curve = -6;
		var resFreqArray = [2, 2.98, 4.75, 6.21, 9, 9.15, 11.87] * freq;
		var resAmpArray = [0.35, 0.23, 0.10, 0.06, 0.07, 0.05, 0.01];
		var resDecArray = [0.86, 0.72, 0.37, 0.55, 0.32, 0.21, 0.16];
		var enva = Env.pairs([[0, 0], [att, 1], [att + dec, 0]], curve).kr;
		var envb = Env.pairs([[0, 0], [att * 5, 0.25], [att * 6, 0.75], [(att * 6) + (dec / 2), 0]], curve).kr;
		var envc = Env.pairs([[0, 0], [att * 5, 0.1], [att * 8, 0.5], [(att * 8) + (dec / 3), 0]], curve).kr;
		var snda = SinOsc.ar(freq, 0, enva);
		var sndb = SinOsc.ar(freq * 2.015, 0, envb);
		var sndc = DynKlank.ar(`[resFreqArray, resAmpArray * audible.(resFreqArray), resDecArray * dec],
			LPF.ar(HPF.ar(CombN.ar(PinkNoise.ar(1), 1 / freq, 1 / freq, -1, envc), freq * 2), (freq * 6).min(18000)));
		var snd = Mix.ar([snda, sndb, sndc]) / 3;
		DetectSilence.ar(snd, 0.0001, 0.5, doneAction: 2);
		snd
	});

// bells/tubularBell.scd -- nicolaariutti, edited by Zé Craum; modified by
// Bruno Ruviaro and Josh Mitchell.
synth.(\tubular_bell, "Tubular Bell", \mallet, "nicolaariutti", "bells/tubularBell.scd", 0.16,
	"A tubular bell: seven inharmonic partials ringing for seconds.",
	{ |freq|
		var harmonics = [1.013, 1.512, 2.113, 2.525, 3.35, 4.57, 6.48];
		var exciter = GrayNoise.ar(Env.perc(0.005, 0.05, 0.05).kr);
		var snd = DynKlank.ar(`[harmonics, [1, 0.78, 0.89, 0.63, 0.31, 0.56, 0.25] * audible.(harmonics * freq),
			[1, 0.9, 0.8, 0.65, 0.45, 0.3, 0.1]], exciter, freq, 0, 9);
		snd = LPF.ar(snd, (freq * 9.5).min(18000));
		DetectSilence.ar(snd, 0.001, 0.5, doneAction: 2);
		snd
	});

File.use(here +/+ "synths.json", "w", { |f|
	f.write("{\n  \"synths\": [\n" ++ entries.join(",\n") ++ "\n  ]\n}\n");
});
"Wrote % synths to %".format(entries.size, compiledDir).postln;

// Quit when run from the command line; stay open in the IDE.
if (Platform.ideName == "none") { 0.exit };
)
