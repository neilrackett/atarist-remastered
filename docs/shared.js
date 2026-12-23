// Copyright (C) 2026 Neil Rackett

globalThis.Remastered = (() => {
	"use strict";

	class DiskError extends Error {}

	const ascii = (b, from, to) => {
		let text = "";
		for (const c of b.subarray(from, to)) text += String.fromCharCode(c);
		return text;
	};
	const toBytes = text => Uint8Array.from(text, c => c.charCodeAt(0));
	const view = b => new DataView(b.buffer, b.byteOffset, b.length);

	const CRC = new Uint32Array(256).map((_, n) => {
		for (let i = 0; i < 8; i++) n = n & 1 ? (n >>> 1) ^ 0xedb88320 : n >>> 1;
		return n;
	});
	function crc32(bytes, crc = 0) {
		crc = ~crc;
		for (const b of bytes) crc = CRC[(crc ^ b) & 255] ^ (crc >>> 8);
		return ~crc >>> 0;
	}

	function crcOfFiles(files) {
		let crc = 0;
		for (const [name, { data }] of files) crc = crc32(data, crc32(new TextEncoder().encode(name), crc));
		return crc;
	}

	const fromBase64 = text => toBytes(atob(text));

	const stamp = (year, month, day, hour) => ({ time: hour << 11, date: (year - 1980) << 9 | month << 5 | day });

	function readStDisk(b) {
		if (b.length < 512) return null;
		const dv = view(b), u16 = o => dv.getUint16(o, true);
		const cluster = b[13] * 512, entries = u16(17);
		const fat = u16(14) * 512, root = fat + b[16] * u16(22) * 512, data = root + entries * 32;
		if (u16(11) !== 512 || !cluster || !b[16] || !entries || data > b.length) return null;

		const files = new Map();
		for (let e = root; e < data && b[e]; e += 32) {
			if (b[e] === 0xe5 || b[e + 11] & 0x18) continue;
			const ext = ascii(b, e + 8, e + 11).trimEnd();
			const name = ascii(b, e, e + 8).trimEnd() + (ext && "." + ext);
			const size = dv.getUint32(e + 28, true);
			const damaged = () => new DiskError(`${name} can't be read: this ST image is damaged or incomplete.`);
			if (size > b.length) throw damaged();
			const out = new Uint8Array(size);
			for (let at = 0, c = u16(e + 26); at < size; at += cluster) {
				const from = data + (c - 2) * cluster, n = Math.min(cluster, size - at);
				if (c < 2 || from + n > b.length) throw damaged();
				out.set(b.subarray(from, from + n), at);
				const w = u16(fat + (c * 3 >> 1));
				c = c & 1 ? w >> 4 : w & 0xfff;
			}
			files.set(name, { data: out, time: u16(e + 22), date: u16(e + 24) });
		}
		return files;
	}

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

	// Amiga disks keep a word's odd bits apart from its even ones
	const SPREAD = Array.from({ length: 256 }, (_, b) => {
		let v = 0;
		for (let i = 0; i < 8; i++) v |= (b >> i & 1) << 2 * i;
		return v;
	});
	const weave = (odd, even) => SPREAD[odd] << 1 | SPREAD[even];

	// ByteKiller, which packed the files of more than one of the games
	function unpack(b) {
		const dv = view(b);
		let from = b.length;
		const long = () => dv.getUint32(from -= 4);
		const size = long();
		long();
		let word = long();
		const bit = () => {
			let low = word & 1;
			word >>>= 1;
			if (!word) {
				const next = long();
				low = next & 1;
				word = (next >>> 1 | 0x80000000) >>> 0;
			}
			return low;
		};
		const bits = n => {
			let v = 0;
			while (n--) v = v << 1 | bit();
			return v;
		};
		const out = new Uint8Array(size);
		let to = size;
		const copy = (n, offset) => { while (n--) out[--to] = out[to + offset]; };
		const bytes = n => { while (n--) out[--to] = bits(8); };
		while (to > 0) {
			if (!bit()) {
				if (bit()) copy(2, bits(8));
				else bytes(bits(3) + 1);
				continue;
			}
			const kind = bits(2);
			if (kind === 3) bytes(bits(8) + 9);
			else if (kind === 2) copy(bits(8) + 1, bits(12));
			else copy(kind + 3, bits(9 + kind));
		}
		return out;
	}

	function makeFloppy(files, { label, serial, tracks, sectors, media, auto = [], time, date }) {
		const SECS = tracks * 2 * sectors, FATSECS = 3, ENTRIES = 112, CLUSTER = 1024;
		const root = (1 + 2 * FATSECS) * 512, data = root + ENTRIES * 32;
		const disk = new Uint8Array(SECS * 512), dv = view(disk);
		const text = (at, s) => { for (let i = 0; i < s.length; i++) disk[at + i] = s.charCodeAt(i); };

		disk.set([0xeb, 0x3c, 0x90]);
		text(3, "REMASTER");
		disk.set([0, 2, 2, 1, 0, 2, ENTRIES, 0, SECS & 255, SECS >> 8, media, FATSECS, 0, sectors, 0, 2, 0], 11);
		disk[38] = 0x29;
		dv.setUint32(39, serial, true);
		text(43, label.padEnd(11) + "FAT12   ");

		const fat = [0xf00 | media, 0xfff];
		const store = bytes => {
			const first = fat.length, last = first + Math.ceil(bytes.length / CLUSTER) - 1;
			if (data + (last - 1) * CLUSTER > disk.length) throw new DiskError("The game's files don't fit on a floppy.");
			disk.set(bytes, data + (first - 2) * CLUSTER);
			for (let c = first; c <= last; c++) fat.push(c < last ? c + 1 : 0xfff);
			return first;
		};
		const entry = (at, name, attr, cluster, size) => {
			const [, base, ext = ""] = /^(\.+|[^.]*)\.?(.*)$/.exec(name);
			text(at, base.padEnd(8) + ext.padEnd(3));
			disk[at + 11] = attr;
			[time, date, date, 0, time, date, cluster].forEach((v, i) => dv.setUint16(at + 14 + 2 * i, v, true));
			dv.setUint32(at + 28, size, true);
		};

		let next = root;
		const add = (...args) => { entry(next, ...args); next += 32; };
		add(label, 8, 0, 0);
		let nextAuto;
		if (auto.length) {
			const folder = store(new Uint8Array(CLUSTER));
			nextAuto = data + (folder - 2) * CLUSTER;
			add("AUTO", 16, folder, 0);
			entry(nextAuto, ".", 16, folder, 0);
			entry(nextAuto + 32, "..", 16, 0, 0);
			nextAuto += 64;
		}
		for (const [name, { data: bytes }] of files) {
			const file = [name, 32, store(bytes), bytes.length];
			if (auto.includes(name)) {
				entry(nextAuto, ...file);
				nextAuto += 32;
			} else {
				add(...file);
			}
		}

		for (const at of [512, 512 + FATSECS * 512]) {
			fat.forEach((v, c) => {
				const o = at + (c * 3 >> 1);
				dv.setUint16(o, dv.getUint16(o, true) | (c & 1 ? v << 4 : v), true);
			});
		}
		return disk;
	}

	function makeZip(folder, files) {
		const locals = [], central = [];
		let at = 0, centralSize = 0;
		for (const [name, { data, time, date }] of files) {
			const path = new TextEncoder().encode(folder + "/" + name);
			const header = (signature, extra) => {
				const h = new Uint8Array(30 + extra + path.length), dv = view(h);
				const o = extra ? 6 : 4;
				dv.setUint32(0, signature, true);
				if (extra) dv.setUint16(4, 20, true);
				[20, 0, 0, time, date].forEach((v, i) => dv.setUint16(o + 2 * i, v, true));
				[crc32(data), data.length, data.length].forEach((v, i) => dv.setUint32(o + 10 + 4 * i, v, true));
				dv.setUint16(o + 22, path.length, true);
				h.set(path, 30 + extra);
				return h;
			};
			const local = header(0x04034b50, 0), entry = header(0x02014b50, 16);
			view(entry).setUint32(42, at, true);
			locals.push(local, data);
			central.push(entry);
			at += local.length + data.length;
			centralSize += entry.length;
		}
		const end = new Uint8Array(22), dv = view(end);
		dv.setUint32(0, 0x06054b50, true);
		dv.setUint16(8, central.length, true);
		dv.setUint16(10, central.length, true);
		dv.setUint32(12, centralSize, true);
		dv.setUint32(16, at, true);
		const zip = new Uint8Array(at + centralSize + end.length);
		let p = 0;
		for (const part of [...locals, ...central, end]) {
			zip.set(part, p);
			p += part.length;
		}
		return zip;
	}

	const games = {}, data = {};

	function identify(b, wanted) {
		// Some disks are for more than one game, so the one whose window it is goes first
		const order = [wanted, ...Object.keys(games).filter(game => game !== wanted)];
		const ask = (method, what) => {
			for (const game of order) {
				const found = games[game][method]?.(what);
				if (found) return { ...found, game };
			}
			return null;
		};
		const no = text => new DiskError(`${text} ${games[wanted].needs}`);
		const known = ask("file", b);
		if (known) return known;
		const start = ascii(b, 0, 8);
		if (start.startsWith("PK")) throw new DiskError("This is a zip. Unzip it and drop what's inside.");
		if (start.startsWith("RSY\0")) throw no("This is an STX image, which this page can't read.");
		if (start.startsWith("HXC")) throw no("This is an HFE image, which this page can't read.");
		if (b[0] === 0x0e && b[1] === 0x0f) throw new DiskError("This is an MSA image. Convert it to .ST first.");
		const files = readStDisk(b);
		if (files) {
			const disk = ask("disk", files);
			if (disk) return disk;
			throw no("This is an ST disk, but not one this page can use.");
		}
		if (start.startsWith("CAPS")) throw no("This is an Amiga disk, but not one this page can use.");
		if (start.startsWith("DOS") || b.length === 901120) {
			throw no("This is an ADF, which this page can't use.");
		}
		throw no("This isn't a file this page can use.");
	}

	return { DiskError, ascii, toBytes, view, crc32, crcOfFiles, fromBase64, stamp, readStDisk, readIpf, weave, unpack, makeFloppy, makeZip, identify, games, data };
})();
