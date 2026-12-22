// Copyright (C) 2026 Neil Rackett

(() => {
	"use strict";

	const { DiskError, ascii, view, crc32, fromBase64, stamp, makeZip, games, data } = Remastered;

	const DIRECTORY = 0x14d6, SECTORS = 0x2800, SECTOR = 512, PAYLOAD = 510;

	function readFile(b, wanted) {
		const dv = view(b);
		for (let at = DIRECTORY, tries = 0; at + 20 <= b.length && tries < 100; tries++) {
			const name = ascii(b, at + 1, at + 9).replace(/\0+$/, ""), ext = ascii(b, at + 9, at + 12).replace(/\0+$/, "");
			if (b[at] === 1 && name + (ext && "." + ext) === wanted) {
				const size = dv.getUint32(at + 16);
				let from = SECTORS + dv.getUint16(at + 14) * SECTOR;
				if (from + Math.ceil(size / PAYLOAD) * SECTOR > b.length) return null;
				const out = new Uint8Array(size);
				for (let to = 0; to < size; to += PAYLOAD, from += SECTOR) {
					out.set(b.subarray(from, from + Math.min(PAYLOAD, size - to)), to);
				}
				return out;
			}
			const next = dv.getUint16(at + 12);
			if (next === 0xffff) break;
			at = DIRECTORY + next;
		}
		return null;
	}

	function unpack(b) {
		if (ascii(b, 0, 4) !== "RNC\x01") return null;
		const out = new Uint8Array(view(b).getUint32(4));
		const word = p => (b[p] ?? 0) | (b[p + 1] ?? 0) << 8;
		let from = 18, buffer = word(from), count = 16, to = 0;
		const skip = n => {
			buffer >>>= n;
			count -= n;
			if (count < 16) {
				buffer |= word(from += 2) << count;
				count += 16;
			}
		};
		const bits = n => {
			const v = buffer & (1 << n) - 1;
			skip(n);
			return v;
		};
		const table = () => {
			const lengths = Array.from({ length: bits(5) }, () => bits(4)), codes = [];
			for (let length = 1, code = 0; length < 16; length++, code <<= 1) {
				lengths.forEach((l, value) => {
					if (l !== length) return;
					let mirrored = 0;
					for (let i = 0; i < length; i++) mirrored |= (code >> i & 1) << length - 1 - i;
					codes.push({ mirrored, length, value });
					code++;
				});
			}
			return codes;
		};
		const next = codes => {
			const found = codes.find(({ mirrored, length }) => (buffer & (1 << length) - 1) === mirrored);
			if (!found) throw new DiskError("This L2RD is damaged: the game on it can't be unpacked.");
			skip(found.length);
			return found.value < 2 ? found.value : 1 << found.value - 1 | bits(found.value - 1);
		};
		skip(2);
		while (to < out.length) {
			const raw = table(), distance = table(), length = table();
			for (let chunks = bits(16); ; ) {
				const n = next(raw);
				if (n) {
					out.set(b.subarray(from, from + n), to);
					to += n;
					from += n;
					count -= 16;
					buffer = buffer & (1 << count) - 1 | word(from) << count;
					count += 16;
				}
				if (--chunks <= 0) break;
				const back = next(distance) + 1;
				for (let i = next(length) + 2; i > 0; i--, to++) out[to] = out[to - back];
			}
		}
		return out;
	}

	const LOADER_CRC = 0xe014a721, DISK_CRC = 0x75988dca, GAME_CRC = 0x4a83cb4e;
	const NOT_NEEDED = [0x8bb43005, 0x21d3e20c, 0xcd77ff65, 0x2f5f7ed8];

	function identify(b) {
		const packed = readFile(b, "L2");
		if (packed) {
			const code = unpack(packed);
			if (!code || crc32(code) !== GAME_CRC) {
				throw new DiskError("This is a Lemmings 2 disk, but it's damaged or isn't the L2RD from PP's hard disk version.");
			}
			return { slot: "disk", bytes: b, code, exact: crc32(b) === DISK_CRC };
		}
		if (b.length > 1 << 18) return null;
		const crc = crc32(b);
		if (crc === LOADER_CRC) return { slot: "loader", bytes: b };
		return NOT_NEEDED.includes(crc) ? { note: "This isn't needed, so it's been left out." } : null;
	}

	const RELEASED = stamp(1993, 1, 1, 12);

	function build({ loader, disk }) {
		const { program, copies } = data.lemmings2;
		const launcher = fromBase64(program);
		for (const [to, from, length] of copies) launcher.set(disk.code.subarray(from, from + length), to);
		const files = new Map([
			["L2RD", { data: disk.bytes, ...RELEASED }],
			["LEMMING2.PRG", { data: launcher, ...RELEASED }],
			["START.TOS", { data: loader.bytes, ...RELEASED }],
		]);
		return { files, zip: makeZip("LEMMINGS2", files) };
	}

	games.lemmings2 = {
		needs: "Lemmings 2 needs START.TOS and L2RD, from PP's hard disk version.",
		file: identify,
		build,
	};
})();
