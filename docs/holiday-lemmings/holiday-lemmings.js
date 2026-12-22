// Copyright (C) 2026 Neil Rackett

(() => {
	"use strict";

	const { DiskError, ascii, toBytes, view, crc32, stamp, readIpf, weave, unpack, games, data, lemmings, holidayLemmingsMenu, holidayLemmingsMusic } = Remastered;

	const SECTOR = 512, SECTORS = 11, DISK = 160 * SECTORS * SECTOR;

	// AmigaDOS keeps the odd bits of each field, then the even ones
	function untangle(b, at, size) {
		const out = new Uint8Array(size), half = size / 2;
		for (let i = 0; i < half; i++) {
			const v = weave(b[at + i], b[at + half + i]);
			out[2 * i] = v >> 8;
			out[2 * i + 1] = v;
		}
		return out;
	}

	function readSectors(b) {
		if (b.length === DISK) return b;
		if (ascii(b, 0, 4) !== "CAPS") return null;
		const disk = new Uint8Array(DISK);
		let found = 0;
		for (const { track, head, runs } of readIpf(b)) {
			for (const run of runs) {
				if (run.length !== 540) continue;
				const [format, number, sector] = untangle(run, 0, 4);
				if (format !== 0xff || number !== track * 2 + head || number > 159 || sector >= SECTORS) continue;
				disk.set(untangle(run, 28, SECTOR), (number * SECTORS + sector) * SECTOR);
				found++;
			}
		}
		return found ? disk : null;
	}

	const ROOT = 880, HEADER = 2, DATA = 8, FILE = -3, FOLDER = 2;

	function readAmigaFiles(disk) {
		const dv = view(disk), files = new Map();
		const long = (block, at) => dv.getUint32(block * SECTOR + at);
		const isBlock = n => n > 1 && n < DISK / SECTOR;
		const seen = new Set();
		const walk = folder => {
			for (let slot = 0; slot < 72; slot++) {
				for (let block = long(folder, 24 + 4 * slot); isBlock(block) && !seen.has(block); block = long(block, 496)) {
					seen.add(block);
					const at = block * SECTOR, kind = dv.getInt32(at + 508);
					if (long(block, 0) !== HEADER) continue;
					if (kind === FOLDER) walk(block);
					if (kind !== FILE) continue;
					const name = ascii(disk, at + 433, at + 433 + Math.min(30, disk[at + 432])).toLowerCase();
					files.set(name, () => {
						const out = new Uint8Array(Math.min(long(block, 324), DISK));
						let to = 0;
						for (let next = long(block, 16); isBlock(next) && long(next, 0) === DATA && to < out.length; next = long(next, 16)) {
							const n = Math.min(long(next, 12), 488, out.length - to);
							out.set(disk.subarray(next * SECTOR + 24, next * SECTOR + 24 + n), to);
							to += n;
						}
						return out;
					});
				}
			}
		};
		if (ascii(disk, 0, 3) === "DOS" && long(ROOT, 0) === HEADER) walk(ROOT);
		return files;
	}

	function pack(b) {
		const size = b.length, at = p => b[size - 1 - p];
		// The last place before each that starts with the same two bytes
		const before = new Int32Array(size), last = new Int32Array(0x10000).fill(-1);
		for (let p = 0; p < size - 1; p++) {
			const pair = at(p) << 8 | at(p + 1);
			before[p] = last[pair];
			last[pair] = p;
		}

		const best = new Array(size + 1);
		best[size] = { cost: 0 };
		for (let p = size - 1; p >= 0; p--) {
			let choice = { cost: Infinity };
			const option = (n, cost, fields) => {
				cost += best[p + n].cost;
				if (cost < choice.cost) choice = { n, cost, fields };
			};
			// How many bytes to keep as they are
			const cheapest = (from, to) => {
				let n = from;
				for (let m = from + 1; m <= Math.min(to, size - p); m++) if (best[p + m].cost + 8 * m < best[p + n].cost + 8 * n) n = m;
				return n;
			};
			const few = cheapest(1, 8), many = cheapest(9, 264);
			option(few, 5 + 8 * few, [[0, 2], [few - 1, 3]]);
			if (p + many <= size) option(many, 11 + 8 * many, [[7, 3], [many - 9, 8]]);
			const longest = Math.min(256, size - p);
			for (let from = before[p], most = 1; from >= 0 && p - from < 4096 && most < longest; from = before[from]) {
				const offset = p - from;
				// Only a longer match than the last is any use
				if (at(p + most) !== at(p + most - offset)) continue;
				let n = 0;
				while (n < 256 && p + n < size && at(p + n) === at(p + n - offset)) n++;
				if (n >= 2 && offset < 256) option(2, 10, [[1, 2], [offset, 8]]);
				if (n >= 3 && offset < 512) option(3, 12, [[4, 3], [offset, 9]]);
				if (n >= 4 && offset < 1024) option(4, 13, [[5, 3], [offset, 10]]);
				for (; most < n; most++) option(most + 1, 23, [[6, 3], [most, 8], [offset, 12]]);
			}
			best[p] = choice;
		}

		const stream = [];
		const put = (v, width) => { while (width--) stream.push(v >> width & 1); };
		for (let p = 0; p < size; p += best[p].n) {
			const { n, fields } = best[p];
			for (const field of fields) put(...field);
			if (fields[0][0] === 0 || fields[0][0] === 7) for (let i = 0; i < n; i++) put(at(p + i), 8);
		}
		const spare = stream.length % 32;
		const long = (from, to) => stream.slice(from, to).reduce((v, bit, i) => v | bit << i, 0) >>> 0;
		const longs = [(long(0, spare) | 1 << spare) >>> 0];
		for (let i = spare; i < stream.length; i += 32) longs.push(long(i, i + 32));
		const out = new Uint8Array(4 * longs.length + 8), dv = view(out);
		longs.forEach((v, i) => dv.setUint32(out.length - 12 - 4 * i, v));
		dv.setUint32(out.length - 8, longs.reduce((a, b) => (a ^ b) >>> 0));
		dv.setUint32(out.length - 4, size);
		return out;
	}

	// The 1991 and 1992 programs are packed too, with the Imploder
	function explode(b, { end, first, steps }) {
		const WIDTHS = [2, 3, 3, 4, 4, 5, 7, 14], LITERALS = [6, 10, 10, 18];
		const OFFSETS = [6, 7, 7, 0x80, 7, 0x81, 0x82, 0x83, 0x80, 0x83, 0x85, 0x86];
		const BASES = [0, 0, 0, 0, 64, 128, 128, 256, 192, 640, 1152, 2304];
		const out = [];
		let at = end, buffer = first, literals = 6;
		const bit = () => {
			let v = buffer >> 7;
			buffer = buffer << 1 & 255;
			if (!buffer) {
				buffer = b[--at] << 1 | v;
				v = buffer >> 8;
				buffer &= 255;
			}
			return v;
		};
		const bits = (n, v = 0) => {
			while (n--) v = v << 1 | bit();
			return v;
		};
		for (;;) {
			while (literals--) out.push(b[--at]);
			if (!--steps) return Uint8Array.from(out);
			let ones = 0;
			while (ones < 4 && bit()) ones++;
			const kind = Math.min(ones, 3);
			const n = ones < 4 ? ones + 2 : bit() ? b[--at] || 256 : bits(3) + 6;
			literals = !bit() ? bit() : !bit() ? 2 + bits(WIDTHS[kind]) : LITERALS[kind] + bits(WIDTHS[kind + 4]);
			const reach = kind + (bit() ? bit() ? 8 : 4 : 0);
			const width = OFFSETS[reach], start = out.length - 1 - BASES[reach];
			const offset = bits(width & 127, width & 128 ? b[--at] : 0);
			for (let i = 0; i < n; i++) out.push(out[start - offset + i]);
		}
	}

	const SANTAS = 29040;
	const RELEASES = [
		{
			slot: "xmas1991", year: 1991, title: "Xmas Lemmings", program: "demo", levels: 1, scenery: [1, 3], tunes: ["rudi"], crc: 0xa9627fe0,
			packed: { end: 0xe0dd, first: 0x98, steps: 13682 }, santas: 0x1abbc,
		},
		{
			slot: "xmas1992", year: 1992, title: "Xmas Lemmings", program: "demo", levels: 1, scenery: [3], tunes: ["rudi", "jb", "kw"], crc: 0x74f3c418,
			packed: { end: 0xe29b, first: 0xa0, steps: 13693 }, santas: 0x1abe4,
		},
		{
			slot: "holiday1993", year: 1993, title: "Holiday Lemmings 1993", program: "holidaylemmings", levels: 8, scenery: [3], tunes: ["rudi", "jb", "kw"], crc: 0xd29c8eb0,
			ranks: ["Flurry", "Blizzard"], santas: 0x1ae60,
		},
		{
			slot: "holiday1994", year: 1994, title: "Holiday Lemmings 1994", program: "holidaylemmings1994", levels: 16, scenery: [3], tunes: ["tune1", "tune2", "tune3"], crc: 0x75c2ef34,
			ranks: ["Frost", "Hail", "Flurry", "Blizzard"], santas: 0x1a5b0,
		},
	];
	const level = n => "level" + String(n).padStart(3, "0");
	const levelsOf = release => Array.from({ length: release.levels }, (_, n) => level(n));
	const sceneryOf = release => release.scenery.flatMap(n => ["ground" + n, "objects" + n]);

	function identifyAmiga(b) {
		const disk = readSectors(b);
		if (!disk) return null;
		const all = readAmigaFiles(disk);
		if (!all.has("icons") || !all.has("leveldata") || !all.has(level(0))) return null;
		let looksLike;
		for (const release of RELEASES) {
			if (!all.has(release.program)) continue;
			looksLike ??= release.title;
			const names = [release.program, "icons", "leveldata", "basicfx", ...sceneryOf(release), ...levelsOf(release), ...release.tunes];
			if (!names.every(name => all.has(name))) continue;
			const files = new Map(names.map(name => [name, all.get(name)()]));
			let crc = 0;
			for (const bytes of files.values()) crc = crc32(bytes, crc);
			if (crc === release.crc) return { slot: release.slot, release, files };
		}
		if (looksLike) throw new DiskError(`This looks like ${looksLike}, but it's damaged, or it's a different release.`);
		return null;
	}

	const ST_FILES = ["BOOT", "PSYGDMA.IMG", "CODE", "ODDTABLE", "ENDPIC.IMG", "ENDSAMPL.E"];
	// The ST's tunes all have the same player in them: we take it from this one
	const TUNE = "CANCAN";
	// What we change or take apart, so it has to be what we expect
	const ST_CRCS = { CODE: 0xe759bcca, BOOT: 0x4c9111c2, [TUNE]: 0xf807c9d4 };

	function identifySt(all) {
		const found = lemmings.identifySt(all);
		if (!found) return null;
		const { files } = found;
		if (![...ST_FILES, "LEVELDAT.A", ...Object.keys(ST_CRCS)].every(name => files.has(name)) || Object.entries(ST_CRCS).some(([name, crc]) => crc32(files.get(name).data) !== crc)) {
			throw new DiskError("The game on this disk has been changed, and the new levels only fit the original.");
		}
		return { slot: "st", files, crack: found.crack };
	}

	const words = (...values) => {
		const out = new Uint8Array(2 * values.length);
		values.forEach((v, i) => view(out).setUint16(2 * i, v));
		return out;
	};

	// The scenery's colours and sizes, and the order of the levels. The game unpacks it on top
	// of itself, so it has to be smaller packed.
	function makeLevelData(theirs, ours, seed, total) {
		const SEED = 10, SET = 0x590, SETS = 5;
		const amiga = unpack(theirs), out = unpack(ours);
		out.set(seed);
		for (let i = 0; i < SETS; i++) {
			const from = i * SET, to = SEED + from;
			out.set(amiga.subarray(from, from + 0x50), to);
			out.set(amiga.subarray(from + 0x70, from + SET), to + 0x70);
		}
		out.set(words(...Array.from({ length: 180 }, (_, i) => 2 * (i % total) + 1)), SEED + SETS * SET);
		return pack(out);
	}

	const LINE = 36;
	const centre = (text, width) => text.padStart(width + text.length >> 1).padEnd(width);

	function makeText(text, mixed) {
		const lines = [];
		let at = text.indexOf("Incorrect Code") + 23;
		do lines.push(text.slice(at, at += 40).trim()); while (text.slice(at + 1, at += 4) === "\xff(\0");
		if (mixed) {
			const { years, holiday } = mixed;
			const levels = years.map(year => `4 Xmas Lemmings levels from ${year}`);
			if (holiday) lines.splice(lines.findIndex(line => line.startsWith("We accept")), 0, ...levels, "Found in Xmas");
			else {
				const music = lines.findIndex(line => line.endsWith("music by"));
				const credit = lines.slice(music, music + 2);
				lines.splice(lines.findIndex(line => line.startsWith("Copyright")) + 1, Infinity, "Featuring", ...levels, ...credit, "A happy Christmas from all at DMA");
			}
		}
		return toBytes(lines.map(line => centre(line, LINE) + "\0").join("") + "\xff\xff");
	}

	// HOLIDAY.DAT: the pictures and text, and where in the game they go. The launcher reads it.
	function makePatches() {
		const parts = [], list = [];
		let size = 8;
		const long = v => words(v >>> 16, v & 0xffff);
		const keep = part => {
			const at = size;
			parts.push([at, part]);
			size += part.length + 3 & ~3;
			return at;
		};
		return {
			put: (address, part) => list.push(long(address), words(part.length), part),
			point: (addresses, part) => {
				const at = keep(part);
				for (const address of addresses) list.push(long(address), words(0), long(at));
			},
			copy: (address, part) => list.push(long(address), words(0xffff), long(keep(part)), long(part.length)),
			finish: () => {
				list.push(long(0));
				const out = new Uint8Array(list.reduce((sum, part) => sum + part.length, size));
				out.set(toBytes("LHOL"));
				view(out).setUint32(4, size);
				for (const [at, part] of parts) out.set(part, at);
				for (const part of list) {
					out.set(part, size);
					size += part.length;
				}
				return out;
			},
		};
	}

	function makeHoliday({ menu, program, text, santas, ranks, perRank, total, tunes, mixed }) {
		const { put, point, copy, finish } = makePatches();
		const { music, rank } = menu.at, { top, middle, bottom, left } = menu.clicks;

		point([0x4ab6], menu.title);
		point([0x3c3a], menu.music);
		point([0x3c72], menu.ranks);
		point([0x4512], menu.blinks);
		put(0xcd20, words(...menu.palette));
		put(0x3c4c, words(music[0]));
		put(0x3c50, words(music[1]));
		put(0x3c82, words(rank[0]));
		put(0x3c86, words(rank[1]));
		put(0x14c8a, words(...menu.faces.flatMap(({ x, y, wait }) => [2 * x, y, wait, 0])));
		put(0x43a0, words(top));
		put(0x43a8, words(bottom));
		put(0x43f0, words(left));
		put(0x43f8, words(middle));
		put(0x4400, words(bottom));
		// Quit restarts the machine, unless the launcher had room to keep TOS and can go back to it
		put(0x440a, words(0x2078, 4, 0x4ed0));

		// The text along the bottom, and the lemmings either side of it, in red
		point([0x4672, 0x7530], makeText(text, mixed));
		put(0xcd46, words(0xe22));
		put(0xcd52, words(0xfaa, 0xe55, 0xf11, 0xe00, 0xd00, 0xb00, 0x700));

		// What it says after a level, two lines at a time, and after the last one
		const messages = text.indexOf("Your access code for Level") - 783;
		for (let at = 0; at < 783; at += 87) {
			for (const line of [at, at + 43]) put(0xd4d0 + line, program.subarray(messages + line, messages + line + 40));
		}
		put(0xd172, toBytes("people will complete all of the levels, "));

		point([0x3bde, 0x41c0], toBytes(ranks.map(name => centre(name, 8)).join("")));
		for (const address of [0x117e, 0x3b30, 0x3ea8, 0x419e, 0x45fc, 0x463c]) put(address, words(perRank));
		put(0x1186, words(total));
		put(0x45ee, words(ranks.length - 1));
		// An access code for a level there isn't is an incorrect one
		put(0x4116, words(0xb27c, total, 0x6400, 0x00e0, 0x51ed, 0x0018, 0x4e71, 0x4e71, 0x4e71));

		// The tunes, which the levels take in turn
		tunes.forEach((name, i) => put(0x16e54 + 12 * i, toBytes(name.padEnd(12, "\0"))));
		put(0x4890, words(tunes.length));

		copy(0x1af30, program.subarray(santas, santas + SANTAS));
		return finish();
	}

	function build({ st, xmas1991, xmas1992, holiday1993, holiday1994 }) {
		const holiday = holiday1994 ?? holiday1993, xmas = [xmas1991, xmas1992].filter(Boolean);
		const main = holiday ?? xmas.at(-1), used = [holiday, ...xmas].filter(Boolean);
		const holidayRanks = holiday?.release.ranks ?? [];
		const ranks = [...holidayRanks, ...xmas.length ? ["Xmas"] : []];
		const { release } = main, original = main.files.get(release.program);
		const program = release.packed ? explode(original, release.packed) : original;
		const levels = used.flatMap(disk => levelsOf(disk.release).map(name => disk.files.get(name)));
		const total = 4 * levels.length;
		const tunes = new Map([holiday1994, holiday1993, ...xmas].filter(Boolean).flatMap(disk => disk.release.tunes.map(name => [name, disk.files.get(name)])));

		const menu = holidayLemmingsMenu.make({
			holiday: holiday && unpack(holiday.files.get("icons")), ranks: holidayRanks.length, xmas: xmas.length && unpack(xmas[0].files.get("icons")),
		});
		const years = xmas.map(disk => disk.release.year);
		const mixed = used.length > 1 && { years, holiday };
		const text = ascii(program), codes = text.indexOf("BasicFX") - 10;
		const patches = makeHoliday({ menu, program, text, santas: release.santas, ranks, perRank: holiday ? 16 : total, total, tunes: [...tunes.keys()], mixed });

		const player = unpack(st.files.get(TUNE).data);
		const ours = new Map([
			["LEMMINGS.PRG", lemmings.makeLauncher(data.holidayLemmings, st.crack)],
			["HOLIDAY.DAT", patches],
			["SAMPLES.DAT", lemmings.makeSamples({ BasicFX: lemmings.readSounds(main.files.get("basicfx")) })],
			["LEVELDAT.A", makeLevelData(main.files.get("leveldata"), st.files.get("LEVELDAT.A").data, program.subarray(codes, codes + 10), total)],
			...levels.map((bytes, n) => [level(n).toUpperCase(), bytes]),
			...Array.from(tunes, ([name, bytes]) => [name.toUpperCase(), pack(holidayLemmingsMusic.convert(name, unpack(bytes), player))]),
		]);
		for (const disk of used) {
			for (const name of sceneryOf(disk.release)) ours.set(name.toUpperCase(), disk.files.get(name));
		}
		const theirs = ST_FILES.map(name => [name, st.files.get(name)]);
		const disks = lemmings.makeDisks("XMASLEMM", 0x584d4153, stamp(release.year, 12, 1, 12), theirs, ours);
		const list = ranks.length > 1 ? `: ${ranks.slice(0, -1).join(", ")} and ${ranks.at(-1)}` : "";
		return { ...disks, note: `It has ${total} levels${list}.` };
	}

	games["holiday-lemmings"] = {
		needs: "Holiday Lemmings needs the Replicants / ST Amigos disk of Lemmings, as an .st image, and any of the Amiga's Christmas and Holiday Lemmings disks, as .adf or .ipf images.",
		file: identifyAmiga,
		disk: identifySt,
		build,
	};
})();
