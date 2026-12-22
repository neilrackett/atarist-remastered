// Copyright (C) 2026 Neil Rackett

// The menu of each Christmas and Holiday Lemmings, redrawn for the ST's 320 x 200
Remastered.holidayLemmingsMenu = (() => {
	"use strict";

	const { ascii, toBytes, view } = Remastered;

	const WIDTH = 320, HEIGHT = 200, SHOWN = 184;
	const SIGN = { w: 48, h: 30 }, FACE = { w: 16, h: 12 };

	const crop = (picture, x, y, w, h) => picture.slice(y, y + h).map(row => row.slice(x, x + w));
	const paste = (picture, piece, x, y) => piece.forEach((row, i) => picture[y + i].set(row, x));
	const copy = picture => picture.map(row => row.slice());
	const sign = (picture, [x, y]) => crop(picture, x, y, SIGN.w, SIGN.h);

	// Pictures here are rows of colour numbers. On the disks they're bits, a plane at a time.
	function fromPlanes(b, at, w, h) {
		return Array.from({ length: h }, (_, y) => Uint8Array.from({ length: w }, (_, x) => {
			let colour = 0;
			for (let p = 0; p < 4; p++) colour |= (b[at + ((p * h + y) * w + x >> 3)] >> 7 - (x & 7) & 1) << p;
			return colour;
		}));
	}

	function toPlanes(picture) {
		const w = picture[0].length, h = picture.length, out = new Uint8Array(w * h / 2);
		picture.forEach((row, y) => row.forEach((colour, x) => {
			for (let p = 0; p < 4; p++) out[(p * h + y) * w + x >> 3] |= (colour >> p & 1) << 7 - (x & 7);
		}));
		return out;
	}

	function readPicture(b) {
		const dv = view(b), chunks = {};
		const end = 8 + dv.getUint32(4);
		for (let p = 12; p + 8 <= end;) {
			const size = dv.getUint32(p + 4);
			chunks[ascii(b, p, p + 4)] = b.subarray(p + 8, p + 8 + size);
			p += 8 + size + (size & 1);
		}
		const { BMHD, CMAP, BODY } = chunks;
		const w = view(BMHD).getUint16(0), h = view(BMHD).getUint16(2);
		const lines = new Uint8Array(w * h / 2);
		for (let p = 0, to = 0; to < lines.length && p < BODY.length;) {
			const n = BODY[p++];
			if (n < 128) {
				lines.set(BODY.subarray(p, p + n + 1), to);
				p += n + 1;
				to += n + 1;
			} else if (n > 128) {
				lines.fill(BODY[p++], to, to += 257 - n);
			}
		}
		const picture = Array.from({ length: h }, (_, y) => fromPlanes(lines.subarray(y * w / 2), 0, w, 1)[0]);
		const palette = Array.from({ length: 16 }, (_, i) => [...CMAP.subarray(3 * i, 3 * i + 3)]);
		return { picture, palette, end };
	}

	function packRow(b) {
		const out = [];
		for (let i = 0; i < b.length;) {
			let n = 1;
			while (i + n < b.length && b[i + n] === b[i]) n++;
			if (n > 2 || (n === 2 && i + 2 >= b.length)) {
				out.push(257 - n, b[i]);
				i += n;
				continue;
			}
			let to = i;
			while (to < b.length && !(to + 2 < b.length && b[to] === b[to + 1] && b[to] === b[to + 2])) to++;
			out.push(to - i - 1, ...b.subarray(i, to));
			i = to;
		}
		return out;
	}

	function writePicture(picture, palette) {
		const chunk = (name, bytes) => {
			const n = bytes.length + (bytes.length & 1);
			return [...toBytes(name), n >> 24, n >> 16 & 255, n >> 8 & 255, n & 255, ...bytes, ...n > bytes.length ? [0] : []];
		};
		const body = picture.flatMap(row => {
			const line = toPlanes([row]);
			return [0, 40, 80, 120].flatMap(p => packRow(line.subarray(p, p + 40)));
		});
		const size = [WIDTH >> 8, WIDTH & 255, 0, HEIGHT];
		const inside = [
			...chunk("BMHD", [...size, 0, 0, 0, 0, 4, 2, 1, 0, 0, 0, 1, 1, 1, 64, 1, 0]),
			...chunk("CMAP", palette.flat()),
			...chunk("BODY", body),
		];
		return Uint8Array.from(chunk("FORM", [...toBytes("ILBM"), ...inside]));
	}

	// The Amiga's menu is twice as wide, so every two pixels become one: the colour between
	// them if there is one, or else the brighter, to keep thin lines. A piece of a picture has
	// to say how far down it goes, as a mix of the darkest two depends on where it is
	function halver(palette) {
		const light = c => [c[0] * 0.3, c[1] * 0.59, c[2] * 0.11];
		const apart = (a, b) => a.reduce((sum, v, i) => sum + (v - b[i]) ** 2, 0);
		const difference = (a, b) => apart(light(a), light(b)) * 3 + apart(a, b) / 9;
		const brightness = palette.map(c => light(c).reduce((a, b) => a + b));
		const between = palette.map(a => palette.map(b => {
			const middle = a.map((v, i) => (v + b[i]) / 2);
			const off = palette.map(c => difference(c, middle));
			const best = off.indexOf(Math.min(...off));
			return off[best] < Math.min(difference(a, middle), difference(b, middle)) * 0.45 ? best : null;
		}));
		return (picture, top = 0) => picture.map((row, y) => Uint8Array.from({ length: row.length / 2 }, (_, x) => {
			const a = row[2 * x], b = row[2 * x + 1];
			if (a === b) return a;
			if (between[a][b] !== null) return between[a][b];
			if ((a === 0 || a === 3) && (b === 0 || b === 3)) return x + y + top & 1 ? a : b;
			return brightness[b] > brightness[a] ? b : a;
		}));
	}

	const swap = (picture, order) => picture.map(row => row.map(colour => order[colour]));

	// The ST's pointer is in colours 4 to 6, which have to be a red sleeve and a pink hand
	const HOLIDAY_ORDER = [0, 1, 2, 5, 8, 3, 13, 7, 4, 9, 10, 11, 12, 6, 14, 15];
	const XMAS_ORDER = [0, 1, 2, 3, 15, 5, 4, 7, 8, 9, 10, 11, 12, 13, 14, 6];
	const reorder = (palette, order) => order.reduce((out, to, from) => (out[to] = palette[from], out), []);

	const BLACK = 0, DARK_RED = 5, PINK = 6, BROWN = 8, YELLOW = 11, BLUE = 13, WHITE = 15;

	// Without room for all of the Holiday menus' lines, these go
	const LEFT_OUT = [31, 81, 112, 114];

	// Each face that blinks: where, how often, and its eyes, as [first, last] columns down from a row
	const HOLIDAY_FACES = [
		[16, 60, 53, [61, [11, 13], [12, 14], [12, 15], [13, 15]], [64, [7, 9], [7, 10], [7, 11], [5, 11], [7, 11], [8, 11]]],
		[136, 57, 103, [61, [5, 7], [6, 7], [7, 7]], [64, [3, 5], [3, 5], [3, 5]]],
		[248, 51, 218, [56, [4, 5], [4, 5], [4, 5], [4, 5]], [54, [9, 10], [8, 11], [8, 11], [7, 12], [7, 11], [7, 11], [7, 10]]],
		[24, 130, 254, [133, [6, 7], [5, 8], [5, 7], [5, 8], [5, 8], [6, 7]], [133, [12, 14], [12, 14], [11, 13], [9, 13], [11, 14], [12, 13]]],
		[88, 129, 140, [133, [6, 9], [6, 10], [6, 10], [6, 10], [6, 9]], [134, [14, 17], [14, 17], [14, 17], [14, 17]]],
		[152, 128, 185, [132, [6, 7], [6, 7], [5, 7], [6, 6]], [132, [9, 12], [9, 12], [9, 13], [9, 12]]],
		[216, 130, 171, [134, [10, 13], [11, 14], [9, 15], [10, 15], [11, 15], [13, 15]]],
	];
	const XMAS_FACES = [[16, 51, 53], [128, 49, 103], [248, 42, 218], [24, 128, 254], [88, 127, 140], [152, 128, 185], [216, 126, 171]];
	const LIDS = [0, 1, 2, 2, 1, 0, 0, 0];

	// What's behind the year on the Holiday menus: a colour, or . for the rocks
	const YEAR = { x: 198, y: 93, rocks: 97 };
	const BEHIND_YEAR = [
		"             8....1b1       1111111111bbb111  11111111110 1111111111.66006661",
		"            .......8b1     111111111bbbbbb11111111111101111111111111066..66611",
		"           ........8bb11  1111111bbbbbb11bb1111111111011111111111111668bb866111",
		"          ..........8bbb111111bbbbbbb18.8bbbb111111.1111111111111111068bbb80111",
		"         ...........8bbbbbbbbbbbbb188....8bbbbbbbbb1111111111111111118b88bb81111",
		"         ............81bbbbbbb1188..... ..81bbbbbbb111111111111111111bb8.8bb11111",
		"        ...............8888888..............88888bb111111111111111111b1..8bb111111",
		"       ..........................................8b111111111111111111ff111f1111111",
		"      ...........................................8b1111111111111111111fffff1111111",
		"     ............................................8b11111111111111111111fff1111111",
		"    .............................................8b11111111111111111111ff11111111",
		"   ..............................................8bb11111111111111111111111111111",
		"  ................................................1bb111111111111111111111111111",
		" .................................................8bbb11111111111111111111111111",
		" ..................................................1bbb11111111111111111111111111",
		"....................................................1bbbb1111111111111111111111bbb",
		" ........ ...........................................1bbbbb111111111111111111bbbbb1",
		"  .....  .............................................8811bbbbbbbbbbbbbbbbbbbb1888..",
		"         .................................................88888888888888888888.....",
		"         .........................................................................",
		"         ..........         ..........        ..........  .......................",
		"        ...........        ...........       ...........    .................",
		"        ...........        ...........       ...........       ..............",
		"        ...........        ..........        ..........        .............",
		"        ..........         ..........        ..........       ..............",
		"       ...........        ...........       ...........     ................",
		"       ...........        ........ .        ........ .     ................",
		"       ..........         ........ .             ... .   ..................",
		"      ...........         .........         ..  .....  .  ................",
		"      ..........         ........ .         .......   . ..................",
		"      .........          ...... ..                   . ..................",
		"     ....... .           .  .....                   .....................",
		"      ..... .              ..  .                     .. .................",
		"       .....                  .                       ..................",
		"          .                ...                         .................",
		"                                                               ........",
		"                                                                ......",
		"",
		"",
	];

	const draw = (picture, rows, left, top) => rows.forEach((row, y) => [...row].forEach((c, x) => { picture[top + y][left + x] = parseInt(c, 16); }));

	// Halved, the M of both logos' TM comes out as an N
	const HOLIDAY_M = ["b22b223", "b2b2b23", "b2bbb23", "b23bb23", "b230b23", "b730b73"];
	const XMAS_M = ["9bb8bb8", "9b9b9b8", "9bbdbb8", "9b8d8b8", "9d808d8"];

	const FX = [
		"      #######   ##      ###",
		"   ##########   ###    ###",
		"  ########      ###   ###",
		"  ###            ###  ##",
		"   ###           ### ###",
		"   ###            #####",
		"   ###  ##        ####",
		"   #######         ###",
		"   ######         #####",
		"    ###           ### ##",
		"    ###          ###  ###",
		"    ###          ##    ###",
		"    ###         ###    ###",
		"     ###        ##      ###",
		"     ##         ##      ##",
	];
	const XMAS = [
		"   ##    ##  ##     ##     ##      ######",
		"  ##    ##  ###   ###    ####    ########",
		"   ##  ##   ###   ###    ####    ##    ##",
		"   ##  ##   #### ####    #  #    ##",
		"    ####    ## ### ##   ##  ##   ##",
		"    ##     ## ### ##   ##  ##   #######",
		"    ##     ##  #  ##   ##  ##    #######",
		"   ####    ##     ##   ######         ##",
		"   ####    ##     ##   ######         ##",
		" ##  ##   ##     ##  ##    ##        ##",
		" ##  ##   ##     ##  ##    ##  ##    ##",
		"##    ##  ##     ##  ##    ##  ########",
		"##    ##  ##     ##  ##    ##   ######",
	];
	const WAVE = "0010201320413201002314620513402210310201000";

	const ROPE = ["aa", "ca", "ca", "3a", "a3", "cc", "3a", "ca", "3c", "ca", "ac", "aa", "ce", "aa", "ac"];

	function write(sign, word, left, top, white) {
		const letters = word.flatMap((row, y) => [...row].flatMap((c, x) => c === "#" ? [[left + x, top + y]] : []));
		for (const [x, y] of letters) for (let i = -1; i < 2; i++) sign[y + i].fill(BLACK, x - 1, x + 2);
		for (const [x, y] of letters) sign[y][x] = white;
	}

	// Only the 1994 disk has the sign for when the music's off
	function makeFxSign(music, { board, wave, white }) {
		const sign = copy(music);
		for (let y = 2; y < 28; y++) sign[y].fill(board, 3, 48);
		[...WAVE].forEach((height, i) => {
			for (let y = 14 - height; y <= 14 + +height; y++) sign[y][i + 4] = wave;
		});
		write(sign, FX, 11, 6, white);
		return sign;
	}

	function xmasMenu(icons) {
		const { picture, palette, end } = readPicture(icons);
		const halve = halver(palette), order = XMAS_ORDER, colours = reorder(palette, order);
		const face = (i, frame, y) => swap(halve(fromPlanes(icons, end + (8 * i + frame) * 192, 32, 12), y), order);
		const title = swap(halve(picture), order).slice(0, SHOWN);
		draw(title, XMAS_M, 303, 102);
		const at = { music: [200, 138], rank: [264, 139] };
		const music = sign(title, at.music);
		return {
			title, colours, at,
			music: [music, makeFxSign(music, { board: 13, wave: 14, white: 12 })],
			ranks: [sign(title, at.rank)],
			faces: XMAS_FACES.map(([x, y, wait], i) => ({ x, y, wait, frames: LIDS.map((_, frame) => face(i, frame, y)) })),
			clicks: { top: 0x8f, middle: 0xa1, bottom: 0xb3, left: 0x12a },
		};
	}

	function holidayMenu(icons, ranks, mixed) {
		const { picture, palette, end } = readPicture(icons);
		const halve = halver(palette), order = HOLIDAY_ORDER, colours = reorder(palette, order);
		const MUSIC = 96 * 30 / 2, RANK = 128 * 69 / 2;
		const fxToo = ranks === 4;
		const screen = (rank, music) => {
			const full = copy(picture);
			paste(full, fromPlanes(icons, end + (fxToo ? 2 * MUSIC : 0) + rank * RANK, 128, 69), 512, 123);
			if (fxToo) paste(full, fromPlanes(icons, end + music * MUSIC, 96, 30), 400, 150);
			return swap(halve(full.filter((_, y) => !LEFT_OUT.includes(y))), order).slice(0, SHOWN);
		};
		const at = { music: [200, 146], rank: [268, 149] };

		const title = screen(0, 0);
		for (let y = 134; y < 138; y++) title[y][104] = y < 137 ? PINK : DARK_RED;
		draw(title, HOLIDAY_M, 305, 103);
		const note = sign(title, at.music);
		const signs = Array.from({ length: ranks }, (_, rank) => sign(screen(rank, 0), at.rank));

		if (mixed) {
			BEHIND_YEAR.forEach((row, i) => [...row].forEach((c, j) => {
				const x = YEAR.x + j, y = YEAR.y + i;
				if (c !== " ") title[y][x] = c === "." ? title[Math.max(0, y - YEAR.rocks)][x] : parseInt(c, 16);
			}));
			const board = copy(signs[0]);
			for (let y = 4; y < 19; y++) board[y].fill(BROWN, 2);
			for (let y = 21; y < 28; y++) board[y].fill(BROWN, 32);
			draw(board, ROPE, 0, 4);
			write(board, XMAS, 4, 5, WHITE);
			signs.push(board);
		}

		const frame = (x, y, eyes, lids) => {
			const face = crop(title, x, y, FACE.w, FACE.h);
			if (lids) for (const [top, ...rows] of eyes) {
				const half = rows.length + 1 >> 1;
				rows.forEach(([from, to], i) => { if (lids === 2 || i < half) face[top - y + i].fill(PINK, from - 2, to - 1); });
				const lid = lids === 1 ? half - 1 : rows.length < 4 ? rows.length - 1 : rows.length - 2;
				face[top - y + lid].fill(DARK_RED, rows[lid][0] - 2, rows[lid][1] - 1);
			}
			return face;
		};
		return {
			title, colours, at,
			music: [note, fxToo ? sign(screen(0, 1), at.music) : makeFxSign(note, { board: YELLOW, wave: BLUE, white: WHITE })],
			ranks: signs,
			faces: HOLIDAY_FACES.map(([x, y, wait, ...eyes]) => ({ x, y, wait, frames: LIDS.map(lids => frame(x, y, eyes, lids)) })),
			clicks: { top: 0x95, middle: 0xa7, bottom: 0xb9, left: 0x110 },
		};
	}

	function make({ holiday, ranks, xmas }) {
		const menu = holiday ? holidayMenu(holiday, ranks, Boolean(xmas)) : xmasMenu(xmas);
		const below = Array.from({ length: HEIGHT - SHOWN }, () => new Uint8Array(WIDTH));
		const joined = pictures => Uint8Array.from(pictures.flatMap(picture => [...toPlanes(picture)]));
		return {
			...menu,
			title: writePicture([...menu.title, ...below], menu.colours),
			palette: menu.colours.map(([r, g, b]) => (r >> 4) << 8 | (g >> 4) << 4 | b >> 4),
			music: joined(menu.music),
			ranks: joined(menu.ranks),
			blinks: joined(menu.faces.flatMap(face => face.frames)),
		};
	}

	return { make };
})();
