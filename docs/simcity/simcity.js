// Copyright (C) 2026 Neil Rackett

(() => {
	"use strict";

	const { DiskError, view, crc32, crcOfFiles, fromBase64, stamp, makeFloppy, makeZip, games, data } = Remastered;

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

	function patch(program, { grow, patches, palettes }) {
		const from = view(program);
		const text = from.getUint32(2), dataSize = from.getUint32(6), end = text + dataSize;
		const image = new Uint8Array(end + grow), dv = view(image);
		image.set(program.subarray(28, 28 + end));

		const relocations = new Set();
		let p = 28 + end + from.getUint32(14), at = from.getUint32(p);
		p += 4;
		if (at) relocations.add(at);
		for (; at && program[p]; p++) {
			at += program[p] === 1 ? 254 : program[p];
			if (program[p] !== 1) relocations.add(at);
		}
		for (const r of relocations) {
			const address = dv.getUint32(r);
			if (address >= end) dv.setUint32(r, address + grow);
		}

		for (const [to, base64, addresses] of patches) {
			const bytes = fromBase64(base64);
			for (let i = 0; i < bytes.length; i++) relocations.delete(to + i);
			image.set(bytes, to);
			for (const a of addresses) relocations.add(to + a);
		}
		for (const [to, palette] of palettes) {
			image.set(image.subarray(palette, palette + 32), to);
			dv.setUint16(to + 30, dv.getUint16(palette));
			dv.setUint16(to, 0x777);
		}

		const table = [];
		const [first, ...rest] = [...relocations].sort((a, b) => a - b);
		let last = first;
		for (const r of rest) {
			let step = r - last;
			for (; step > 254; step -= 254) table.push(1);
			table.push(step);
			last = r;
		}
		const out = new Uint8Array(28 + image.length + 4 + table.length + 1), head = view(out);
		out.set(program.subarray(0, 28));
		head.setUint32(6, dataSize + grow);
		head.setUint32(14, 0);
		out.set(image, 28);
		head.setUint32(28 + image.length, first);
		out.set(table, 32 + image.length);
		return out;
	}

	const GAME_CRC = 0x5b512622, RESOURCE_CRC = 0xefd8212a, CITIES_CRC = 0x72ef1907;
	const CITIES = ["BERN", "BOSTON", "DETROIT", "DULLSVIL", "HAMBURG", "RIO", "SANFRAN", "TOKYO"].map(name => name + ".PSN");

	function identify(all) {
		if (!all.has("SIMCITY.PRG")) return null;
		const packed = all.get("SIMCITY.DAT")?.data, resource = all.get("SIMCITY.RSC")?.data;
		if (!packed || !resource || crc32(packed) !== GAME_CRC || crc32(resource) !== RESOURCE_CRC) {
			throw new DiskError("This is SimCity, but a different release: its SIMCITY.DAT or SIMCITY.RSC isn't the one this needs.");
		}
		const missing = CITIES.filter(name => !all.has(name));
		if (missing.length) throw new DiskError(`This is SimCity, but some of its cities are missing: ${missing.join(", ")}.`);
		const cities = CITIES.map(name => [name, all.get(name)]);
		return { slot: "st", packed, resource, cities, exact: crcOfFiles(cities) === CITIES_CRC };
	}

	const RELEASED = stamp(1989, 1, 1, 12);

	function build({ st }) {
		const { alert, ...patches } = data.simcity;
		const program = unpack(st.packed.subarray(28, 28 + view(st.packed).getUint32(2)));
		const resource = st.resource.slice();
		resource.set(fromBase64(alert[1]), alert[0]);
		const files = new Map([
			["SIMCITY.PRG", { data: patch(program, patches), ...RELEASED }],
			["SIMCITY.RSC", { data: resource, ...RELEASED }],
			...st.cities,
		]);
		const floppy = makeFloppy(files, {
			label: "SIMCITY", serial: 0x53494d43, tracks: 80, sectors: 9, media: 0xf9, ...RELEASED,
		});
		return { files, floppy, zip: makeZip("SIMCITY", files) };
	}

	games.simcity = {
		needs: "SimCity needs the 1989 Maxis disk, as an .st image.",
		disk: identify,
		build,
	};
})();
