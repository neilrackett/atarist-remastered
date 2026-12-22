// Copyright (C) 2026 Neil Rackett

// The Amiga's Christmas tunes, for the player that the ST's own tunes come with
Remastered.holidayLemmingsMusic = (() => {
	"use strict";

	const { view } = Remastered;

	// What the sound chip plays for each of the Amiga's samples, from their pitch and loudness.
	//   root    the note to play for the Amiga's middle one: 24 is C2
	//   levels  the volume, in hex, one digit every `every` VBLs, before it goes quiet
	//   wobble  a vibrato's step and its width, in periods
	// Drums also have:
	//   slide   semitones from the note, one a VBL
	//   parts   what each level is of: Tone, Noise or Both
	//   noise   the noise's period: the lower, the brighter
	const SOUNDS = {
		bass3: { root: 27, every: 2, levels: "EEDDDDDDDDDCCCCCB9752" },
		bass4: { root: 15, every: 1, levels: "EEEEEDDCCA8642" },
		new4: { root: 15, every: 1, levels: "FFEEEEEEEDDCCBA8642" },
		new2: { root: 21, every: 1, levels: "EDDDDDCCCCCCCBBBA8642" },

		new5: { root: 51, every: 1, levels: "FEDCBBAAAAAAAA999988765432" },
		new8: { root: 51, every: 2, levels: "CDDDEEEDDCCBBA9742", wobble: [2, 6] },
		in12: { root: 35, every: 4, levels: "CDDCCCCCCBBBBA9852", wobble: [2, 8] },
		in14: { root: 47, every: 2, levels: "EEDDCBAA99888877766544332" },
		in10: { root: 55, every: 4, levels: "EDDCCCBBAAAA99988877766655443322" },
		in11: { root: 31, every: 4, levels: "EEDDDCCCCCBBBAAA999888777666555444333222" },
		bleep1: { root: 36, every: 2, levels: "DDCCCCCCCCCCB852", wobble: [2, 6] },
		highnote: { root: 60, every: 2, levels: "DEDCBAA98642" },
		lead11: { root: 46, every: 2, levels: "CCCCCCCCCCCCCCCCCCB852", wobble: [2, 6] },
		blaster1: { root: 39, every: 1, levels: "CDDDDDDDCBA8642", wobble: [1, 4] },
		blaster2: { root: 39, every: 1, levels: "CDDDDDCCCBA8642" },
		organ2: { root: 39, every: 1, levels: "CDDDDDDDDCCCBA98765432" },
		mega: { root: 51, every: 2, levels: "DEDCCDDDDCCDDDDDDCCB97531", wobble: [2, 6] },
		new7: { root: 51, every: 1, levels: "CBAAAAAA98765432", slide: [12, 12, 0], parts: "BT", noise: 3 },

		drum: { root: 26, every: 1, levels: "FEDCCBBA97531", slide: [5, 3, 1, 0, 0, -1, -1, -2, -2, -3], parts: "BT", noise: 20 },
		asnare: { root: 28, every: 1, levels: "FFEDCBA98642", slide: [12, 5, 2, 0, 0, -1, -2], parts: "BBBBNN", noise: 9 },
		drum2: { root: 48, every: 1, levels: "FFEDCA98654321", slide: [5, 1, -2, -4, -5, -6], parts: "BBBBNN", noise: 11 },
		in3: { root: 31, every: 1, levels: "DEDCA741", slide: [7, 0, -5, -10, -13, -15, -16], parts: "BT", noise: 24 },
		in7: { root: 31, every: 1, levels: "EEEDCA742", slide: [7, 0, -5, -10, -13, -15, -16], parts: "BT", noise: 24 },
		in6: { root: 44, every: 1, levels: "EEDCBA8642", slide: [7, 2, 0, -1, -1, -2], parts: "BBBNN", noise: 7 },
		in4: { root: 44, every: 1, levels: "7642", slide: [0], parts: "N", noise: 1 },
		in5: { root: 44, every: 1, levels: "98652", slide: [0], parts: "N", noise: 2 },
	};

	// Each tune's numbers for its samples
	const TUNES = {
		rudi: { 1: "bass3", 2: "new5", 3: "new8", 13: "drum", 14: "asnare" },
		jb: { 1: "in12", 3: "in3", 4: "in4", 5: "in5", 6: "in6", 7: "in7", 11: "in14" },
		kw: { 1: "in10", 2: "in11" },
		tune1: { 1: "bass4", 3: "bleep1", 4: "drum2", 5: "highnote", 6: "lead11", 7: "new2" },
		tune2: { 5: "bass3", 9: "blaster1", 10: "blaster2", 11: "new4", 12: "organ2", 13: "drum2" },
		tune3: { 2: "mega", 3: "new5", 4: "new7", 5: "bass3", 12: "organ2", 13: "drum2" },
	};

	const VOICES = 3, FIRST_ROW = 3, ROW = 12;
	const CUT = 0x43, HOLD = 0x56, LONGEST = 0x88, RESTART = 0xde;

	// One channel's notes, and the rows they start on. The row before the first only sets the volume.
	function readChannel(b, channel) {
		const notes = [];
		let row = -1;
		for (let at = FIRST_ROW + 3 * channel; ; at += ROW) {
			const [note, instrument, effect] = b.subarray(at, at + 3);
			if (note || effect === CUT) notes.push({ row, note, instrument });
			if (effect === RESTART) return { notes, rows: row + 1 };
			row += effect > HOLD && effect <= LONGEST ? effect - HOLD : 1;
		}
	}

	// F1, about as low as the ST's own tunes go: any lower is more of a buzz than a note
	const LOWEST = 17;

	function arrange({ note, instrument, row }, samples, sounds) {
		if (!note) return { row };
		const sound = SOUNDS[samples[instrument]];
		// The Amiga's middle note is its 16th, and its lowest three are a semitone out
		let pitch = sound.root + note - (note < 4 ? 17 : 16);
		while (pitch < LOWEST) pitch += 12;
		return { row, pitch, instrument: sounds.indexOf(sound), drum: sound.noise };
	}

	const NEW_SOUND = 0x80, REST = 0x40, CARRY_ON = 0x20, END = 0xff;

	// Each channel as a list of patterns, `size` rows each, that any of them can use again
	function makePatterns(channels, rows, size) {
		const patterns = [], numbers = new Map();
		const orders = channels.map(notes => {
			const order = [];
			let now = {}, next = 0;
			for (let row = 0; row < rows;) {
				const out = [], end = row + size;
				let instrument = null;
				while (row < end) {
					const starts = notes[next]?.row === row;
					if (starts) now = notes[next++];
					// 32 rows is the longest a step can last
					const until = Math.min(end, row + 32, notes[next]?.row ?? end), length = until - row - 1;
					if (!now.pitch) out.push(REST | length);
					else if (!starts) out.push(CARRY_ON | length, now.pitch);
					else if (now.instrument === instrument && !now.drum) out.push(length, now.pitch);
					else out.push(NEW_SOUND | length, instrument = now.instrument, now.pitch);
					row = until;
				}
				out.push(END);
				const key = out.join();
				if (!numbers.has(key)) numbers.set(key, patterns.push(out) - 1);
				order.push(numbers.get(key));
			}
			return [...order, END];
		});
		return { orders, patterns };
	}

	const PARTS = { T: 0, B: 0x80, N: 0xc0 };

	// The player reads what comes before the list of levels as the sound's numbers, except for
	// the noise, which is ours. It skips the first level when they're one VBL each.
	function makeSound({ every, levels, wobble = [0, 0], parts = "T", noise = 0 }, number) {
		const volumes = Array.from(levels, (level, i) => parseInt(level, 16) | PARTS[parts[i] ?? parts.at(-1)]);
		if (every === 1) volumes.unshift(volumes[0]);
		return [noise, number, every, ...wobble, ...volumes, 0, END];
	}

	// The slide starts again when it ends, so it has to outlast the drum
	const makeSlide = ({ slide = [0], levels }) => [1, ...slide, ...slide.length > 1 ? Array(levels.length).fill(slide.at(-1)) : [], END];

	const ADDRESS = 0x74560, SPACE = 0x1200, PLAYER = 0x5e8;
	const address = at => [ADDRESS + at >>> 16, ADDRESS + at & 0xffff];
	const COUNTER = address(0x524), NOISE = address(0x49c);
	const VBLS = 50.053, TIMER = 709379, TICKS = 6;

	function convert(name, theirs, ours) {
		const samples = TUNES[name], sounds = Object.values(samples).map(sample => SOUNDS[sample]);
		const channels = Array.from({ length: VOICES }, (_, i) => readChannel(theirs, i));
		const rows = Math.round(channels[0].rows / 16) * 16;
		const notes = channels.map(channel => channel.notes.map(note => arrange(note, samples, sounds)));
		const vblsARow = TICKS * (view(theirs).getUint16(0, true) + 1) / TIMER * VBLS;

		const sizeOf = ({ orders, patterns }) => [...orders, ...patterns].reduce((sum, list) => sum + list.length, 4 * patterns.length);
		const { orders, patterns } = [16, 32, 64].map(size => makePatterns(notes, rows, size)).reduce((a, b) => sizeOf(b) < sizeOf(a) ? b : a);

		// Each table of addresses, where the player refers to it, and what it lists. A sound's
		// noise goes before its address, where the player doesn't look.
		const tables = [
			{ users: [0x334], lists: sounds.map(makeSlide) },
			{ users: [0x302], lists: sounds.map(makeSound), before: 1 },
			{ users: [0x3e], lists: orders },
			{ users: [0x80, 0x2c8], lists: patterns },
		];

		const out = new Uint8Array(SPACE), dv = view(out);
		out.set(ours.subarray(0, PLAYER));
		const code = (at, ...words) => {
			words.forEach((word, i) => dv.setUint16(at + 2 * i, word));
			return at + 2 * words.length;
		};

		// Its rows last a whole number of VBLs, which is too coarse. This counts in 256ths.
		const tick = PLAYER;
		const noise = code(tick, 0x0479, 256, ...COUNTER, 0x4e75);
		code(0x10, 0);
		code(0xca, 0x6100, tick - 0xcc, 0x4e71);
		code(0xf0, 0x0679, Math.round(256 * vblsARow), ...COUNTER, 0x4e71);
		// All its drums share one noise. This takes the sound's own, when it has one.
		let table = code(noise, 0x0280, 0, 0x7f, 0x4a2a, -5, 0x6708, 0x13ea, -5, ...NOISE, 0x4e75);
		code(0x328, 0x4eb9, ...address(noise));

		let to = table + 4 * tables.flatMap(({ lists }) => lists).length;
		for (const { users, lists, before = 0 } of tables) {
			for (const user of users) code(user, ...address(table));
			for (const list of lists) {
				out.set(list, to);
				table = code(table, ...address(to + before));
				to += list.length;
			}
		}
		return out.slice(0, to + 1 & ~1);
	}

	return { convert };
})();
