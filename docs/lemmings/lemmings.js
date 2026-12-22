// Copyright (C) 2026 Neil Rackett

(() => {
	"use strict";

	const { DiskError, ascii, view, crc32, crcOfFiles, fromBase64, stamp, makeFloppy, makeZip, games, data } = Remastered;

	function readIpf(b) {
		const dv = view(b), images = new Map(), tracks = [];
		for (let p = 0; p + 12 <= b.length;) {
			const id = ascii(b, p, p + 4), size = dv.getUint32(p + 4);
			const field = i => dv.getUint32(p + 12 + 4 * i);
			if (size < 12) throw new DiskError("This IPF image is damaged.");
			let next = p + size;
			if (id === "IMGE") {
				images.set(field(13), { track: field(0), head: field(1), blocks: field(10) });
			} else if (id === "DATA") {
				const image = images.get(field(3)), base = next, runs = [];
				next += field(0);
				if (!image || next > b.length) throw new DiskError("This IPF image is damaged or incomplete.");
				for (let i = 0; i < image.blocks && next > base; i++) {
					const block = base + 32 * i;
					const inBits = dv.getUint32(block + 20) & 4;
					let q = base + dv.getUint32(block + 28);
					while (q < next && b[q]) {
						const type = b[q] & 31;
						let width = b[q++] >> 5, count = 0;
						while (width--) count = count * 256 + b[q++];
						const bytes = inBits ? Math.ceil(count / 8) : count;
						if (type === 2) runs.push(b.subarray(q, q + bytes));
						if (type !== 5) q += bytes;
					}
				}
				tracks.push({ ...image, runs });
			}
			p = next;
		}
		return tracks;
	}

	const SPREAD = Array.from({ length: 256 }, (_, b) => {
		let v = 0;
		for (let i = 0; i < 8; i++) v |= (b >> i & 1) << 2 * i;
		return v;
	});
	const word = (b, i) => SPREAD[b[i]] << 1 | SPREAD[b[i + 1]];

	const SECTOR = 1024, SECTORS = 6, TRACK = SECTOR * SECTORS;
	const RAWTRACK = 2 + SECTORS * (2 + SECTOR);
	const DIRECTORY = 2 * TRACK;

	function readAmigaDisk(ipf) {
		const disk = new Uint8Array(160 * TRACK);
		let bad = 0, found = 0;
		for (const { track, head, runs } of readIpf(ipf)) {
			const raw = runs.find(r => r.length === RAWTRACK);
			if (!raw || track > 79) continue;
			found++;
			for (let s = 0; s < SECTORS; s++) {
				const from = 2 + s * (2 + SECTOR);
				const to = (track * 2 + head) * TRACK + s * SECTOR;
				let sum = 0;
				for (let i = 0; i < SECTOR; i += 2) {
					const w = word(raw, from + 2 + i);
					disk[to + i] = w >> 8;
					disk[to + i + 1] = w;
					sum = sum + w & 0xffff;
				}
				if (sum !== word(raw, from)) bad++;
			}
		}

		const dv = view(disk), files = new Map();
		let at = 0;
		for (let e = DIRECTORY; found && e < DIRECTORY + 4096; e += 16) {
			const name = ascii(disk, e, e + 12).replace(/[\0\xff].*$/s, "");
			if (!/^[ -~]+$/.test(name)) break;
			const size = dv.getUint32(e + 12);
			if (at + size > disk.length) break;
			files.set(name, disk.subarray(at, at + size));
			at += Math.ceil(size / SECTOR) * SECTOR;
		}
		return { files, bad };
	}

	function readSounds(b) {
		const dv = view(b), sounds = [];
		for (let p = 0; p + 12 <= b.length && ascii(b, p, p + 4) === "FORM";) {
			const end = Math.min(p + 8 + dv.getUint32(p + 4), b.length);
			for (let q = p + 12; q + 8 <= end;) {
				const size = dv.getUint32(q + 4);
				if (ascii(b, q, q + 4) === "BODY") sounds.push(new Int8Array(b.slice(q + 8, q + 8 + size).buffer));
				q += 8 + size + (size & 1);
			}
			p = end + (end & 1);
		}
		return sounds;
	}

	const SAMPLES = [
		["FullFX", 3, 8868, 5872],
		["BasicFX", 0, 4092, 7389],
		["BasicFX", 6, 1148, 6592],
		["BasicFX", 10, 3956, 14778],
		["BasicFX", 1, 4064, 6592],
		["FullFX", 5, 4458, 8779],
		["BasicFX", 9, 1150, 8287],
		["FullFX", 7, 4980, 8779],
		["FullFX", 0, 5100, 9309],
		["BasicFX", 2, 6344, 7389],
		["BasicFX", 3, 1736, 9852],
		["BasicFX", 4, 5366, 7389],
		["FullFX", 9, 3992, 8287],
		["BasicFX", 5, 4328, 9852],
		["FullFX", 1, 6044, 8287],
		["FullFX", 6, 1566, 8287],
		["FullFX", 2, 512, 5231],
		["BasicFX", 8, 596, 4654],
		["BasicFX", 7, 3096, 6592],
	];
	const RATE = 12517;

	function limitDenominator(n, d, max) {
		let a = n, b = d;
		while (b) [a, b] = [b, a % b];
		n /= a;
		d /= a;
		if (d <= max) return [n, d];
		let [p0, q0, p1, q1, x, y] = [0, 1, 1, 0, n, d];
		for (;;) {
			const k = Math.floor(x / y);
			if (q0 + k * q1 > max) break;
			[p0, q0, p1, q1, x, y] = [p1, q1, p0 + k * p1, q0 + k * q1, y, x - k * y];
		}
		const k = Math.floor((max - q0) / q1);
		const near = [p1, q1], other = [p0 + k * p1, q0 + k * q1];
		const off = ([p, q]) => Math.abs(p / q - n / d);
		return off(near) <= off(other) ? near : other;
	}

	function resample(x, up, down) {
		const bessel = v => {
			let sum = 1, term = 1;
			for (let k = 1; k < 60; k++) sum += term *= (v / 2 / k) ** 2;
			return sum;
		};
		const widest = Math.max(up, down), half = 10 * widest;
		const taps = new Float64Array(2 * half + 1);
		let total = 0;
		for (let i = 0; i < taps.length; i++) {
			const t = (i - half) / widest;
			const sinc = t ? Math.sin(Math.PI * t) / (Math.PI * t) : 1;
			taps[i] = sinc * bessel(5 * Math.sqrt(1 - ((i - half) / half) ** 2)) / bessel(5);
			total += taps[i];
		}
		for (let i = 0; i < taps.length; i++) taps[i] *= up / total;
		const y = new Float64Array(Math.ceil(x.length * up / down));
		for (let k = 0; k < y.length; k++) {
			const centre = k * down + half;
			const last = Math.min(x.length - 1, Math.floor(centre / up));
			let sum = 0;
			for (let i = Math.max(0, Math.ceil((centre - 2 * half) / up)); i <= last; i++) {
				sum += x[i] * taps[centre - i * up];
			}
			y[k] = sum;
		}
		return y;
	}

	function roundHalfEven(v) {
		const f = Math.floor(v), r = v - f;
		return r > 0.5 || (r === 0.5 && f & 1) ? f + 1 : f;
	}

	function makeSamples(sounds) {
		const datas = SAMPLES.map(([file, index, size, rate]) => {
			const y = resample(sounds[file][index].subarray(0, size), ...limitDenominator(RATE, rate, 2000));
			const out = new Int8Array(y.length + (y.length & 1));
			y.forEach((v, i) => { out[i] = Math.max(-128, Math.min(127, roundHalfEven(v))); });
			return out;
		});
		let at = 8 + 8 * datas.length;
		const out = new Uint8Array(datas.reduce((sum, d) => sum + d.length, at)), dv = view(out);
		dv.setUint32(0, 0x4c534658);
		dv.setUint16(4, datas.length);
		dv.setUint16(6, 1);
		datas.forEach((d, i) => {
			dv.setUint32(8 + 8 * i, at);
			dv.setUint32(12 + 8 * i, d.length);
			out.set(new Uint8Array(d.buffer), at);
			at += d.length;
		});
		return out;
	}

	function unpackLauncher(b) {
		if (b.length < 28) return null;
		const dv = view(b), start = 28 + dv.getUint32(2);
		if (start + 12 > b.length || ascii(b, start, start + 4) !== "LSD!") return null;
		const size = dv.getUint32(start + 4);
		let from = start + 4 + dv.getUint32(start + 8), to = size;
		if (from > b.length || size < 28 || size > 65536) return null;
		const out = new Uint8Array(size);

		from -= b[from - 2] & 0x80 ? 3 : 2;
		let byte = b[--from];
		const bit = () => {
			let top = byte >> 7;
			byte = byte << 1 & 255;
			if (!byte) {
				const next = b[--from];
				byte = (next << 1 | top) & 255;
				top = next >> 7;
			}
			return top;
		};
		const bits = n => {
			let v = 0;
			while (n--) v = v << 1 | bit();
			return v;
		};
		const ones = max => {
			let n = 0;
			while (n < max && bit()) n++;
			return n;
		};

		for (;;) {
			if (bit()) {
				let n = 1;
				if (bit()) {
					for (const [width, base] of [[2, 2], [2, 5], [3, 8], [10, 15]]) {
						const v = bits(width);
						n = base + v;
						if (v !== (1 << width) - 1) break;
					}
				}
				while (n--) out[--to] = b[--from];
			}
			if (from <= start + 12) break;
			const [width, base] = [[0, 2], [0, 3], [1, 4], [2, 6], [10, 10]][ones(4)];
			const n = base + bits(width);
			let offset;
			if (n === 2) {
				offset = bit() ? 0x40 + bits(9) : bits(6);
			} else {
				const [w, o] = [[8, 0x20], [5, 0], [12, 0x120]][ones(2)];
				offset = o + bits(w);
			}
			for (let i = 0; i < n; i++, to--) out[to - 1] = out[to - 1 + offset + n];
		}
		return to === 0 ? out.subarray(28, 28 + view(out).getUint32(2)) : null;
	}

	const MARKER = "CRACK LAUNCHER GOES HERE";
	const LAUNCHER_CRC = 0x3f31666c;
	const GAME_CRC = 0x8036a449;
	const LEFT_OUT = ["LEMMINGS.PRG", "DESKTOP.INF", "NEWDESK.INF"];
	const NEEDED = ["AIN", "BOOT", "CODE", "INTROPAR.T2", "PSYGDMA.IMG", "LEVEL000", "GROUND1", "OBJECTS1"];

	function identifyAmiga(b) {
		const { files, bad } = readAmigaDisk(b);
		if (!files.has("BasicFX") || !files.has("FullFX")) {
			if (files.has("noises")) return { note: "This is Amiga disk 1, which isn't needed: the sounds are all on disk 2." };
			throw new DiskError("This is an Amiga disk, but not disk 2 of the original Lemmings.");
		}
		if (bad) throw new DiskError(`This Amiga image is damaged: ${bad} of its sectors can't be read properly.`);
		const sounds = { BasicFX: readSounds(files.get("BasicFX")), FullFX: readSounds(files.get("FullFX")) };
		const known = SAMPLES.every(([file, i, size]) => {
			const extra = (sounds[file][i]?.length ?? 0) - size;
			return extra === 2 || extra === 4;
		});
		if (!known) throw new DiskError("This is Amiga Lemmings disk 2, but a different release: its sounds aren't where they should be.");
		return { slot: "amiga", sounds };
	}

	function identifySt(all) {
		if (![...NEEDED, "LEMMINGS.PRG"].every(name => all.has(name))) return null;
		const crack = unpackLauncher(all.get("LEMMINGS.PRG").data);
		if (!crack || crc32(crack) !== LAUNCHER_CRC) {
			throw new DiskError("This is a different release of the Replicants / ST Amigos disk: its LEMMINGS.PRG isn't the one this needs.");
		}
		const files = new Map([...all].filter(([name]) => !LEFT_OUT.includes(name)).sort(([a], [b]) => a < b ? -1 : 1));
		const exact = crcOfFiles([...files].filter(([name]) => name !== "LEMMINGS.DOC")) === GAME_CRC;
		return { slot: "st", files, crack, exact };
	}

	const RELEASED = stamp(1991, 2, 14, 12);

	function build({ st, amiga }) {
		const launcher = fromBase64(data.lemmings);
		launcher.set(st.crack, ascii(launcher, 0, launcher.length).indexOf(MARKER));

		const files = new Map([
			...st.files,
			["LEMMINGS.PRG", { data: launcher, ...RELEASED }],
			["SAMPLES.DAT", { data: makeSamples(amiga.sounds), ...RELEASED }],
		].sort(([a], [b]) => a < b ? -1 : 1));
		const floppy = makeFloppy(files, {
			label: "LEMMINGS", serial: 0x4c454d4d, tracks: 82, sectors: 11, media: 0xf0, auto: ["LEMMINGS.PRG"], ...RELEASED,
		});
		return { files, floppy, zip: makeZip("LEMMINGS", files) };
	}

	games.lemmings = {
		needs: "Lemmings needs the Replicants / ST Amigos disk, as an .st image, and disk 2 of the Amiga version, as an .ipf image.",
		file: b => ascii(b, 0, 4) === "CAPS" ? identifyAmiga(b) : null,
		disk: identifySt,
		build,
	};
})();
