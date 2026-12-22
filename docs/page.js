// Copyright (C) 2026 Neil Rackett

(() => {
	"use strict";

	const { DiskError, games, identify } = Remastered;
	const BIGGEST = 8 << 20;
	let queue = Promise.resolve();

	for (const w of document.querySelectorAll(".window.hidden")) delete games[w.id];

	const windows = [...document.querySelectorAll(".window")].filter(w => w.id in games).map(element => ({
		element, id: element.id, title: element.querySelector("h2").textContent,
		slots: {}, sizes: {}, urls: [],
		find: what => element.querySelector(what),
	}));

	function say(win, text, name, problem) {
		const p = document.createElement("p");
		if (problem) p.className = "problem";
		if (name) {
			const b = document.createElement("b");
			b.textContent = name;
			p.append(b, ": ");
		}
		p.append(text);
		win.find(".messages").append(p);
	}

	async function add(file, win) {
		let found;
		try {
			if (file.size > BIGGEST) throw new DiskError(`This is too big to be one of these. ${games[win.id].needs}`);
			let bytes;
			try {
				bytes = new Uint8Array(await file.arrayBuffer());
			} catch {
				throw new DiskError("This can't be read. If it's a folder, drop the files inside it instead.");
			}
			found = identify(bytes, win.id);
		} catch (e) {
			if (!(e instanceof DiskError)) console.error(e);
			say(win, e instanceof DiskError ? e.message : "This is damaged, or isn't a file this page can read.", file.name, true);
			return null;
		}
		if (found.note) {
			say(win, found.note, file.name);
			return null;
		}
		const owner = windows.find(w => w.id === found.game);
		if (owner !== win) say(win, `This is for ${owner.title}, so it's in that window.`, file.name);
		owner.slots[found.slot] = found;
		owner.sizes[found.slot] = file.size;
		const all = Object.values(owner.sizes);
		owner.find(".info").textContent = `${all.reduce((a, b) => a + b)} bytes used in ${all.length} item${all.length > 1 ? "s" : ""}.`;
		const slot = owner.find(`[data-slot="${found.slot}"]`);
		slot.className = "ready";
		slot.querySelector(".dim").textContent = "Ready: " + file.name;
		if (found.exact === false) say(owner, "Some of the game's files aren't the same as on the disk this was made for. It may still work.", file.name);
		return owner;
	}

	function make(win) {
		const result = win.find(".result");
		result.hidden = true;
		win.urls.forEach(URL.revokeObjectURL);
		win.urls = [];
		// It takes every disk, and one or more of any that are marked data-any
		const slots = selector => [...win.element.querySelectorAll(selector)];
		const filled = slot => slot.dataset.slot in win.slots;
		const any = slots("[data-any]");
		if (!slots("[data-slot]:not([data-any])").every(filled) || (any.length && !any.some(filled))) return;
		let made;
		try {
			made = games[win.id].build(win.slots);
		} catch (e) {
			console.error(e);
			say(win, e instanceof DiskError ? e.message : "Something went wrong making the new version: " + e.message, "", true);
			return;
		}
		for (const link of result.querySelectorAll("[data-file]")) {
			const kind = link.dataset.file;
			link.href = URL.createObjectURL(new Blob([made[kind]], { type: kind === "zip" ? "application/zip" : "application/octet-stream" }));
			win.urls.push(link.href);
		}
		if (made.note) result.querySelector(".made").textContent = made.note;
		result.hidden = false;
		result.querySelector("h3").focus({ preventScroll: true });
		result.scrollIntoView({ block: "nearest" });
	}

	function take(files, win) {
		files = [...files];
		if (!files.length) return;
		queue = queue.then(async () => {
			for (const w of windows) w.find(".messages").replaceChildren();
			const changed = new Set();
			for (const file of files) changed.add(await add(file, win));
			changed.delete(null);
			changed.forEach(make);
		});
	}

	for (const win of windows) {
		const input = win.find("input");
		win.find(".pick button").onclick = () => input.click();
		input.onchange = () => {
			take(input.files, win);
			input.value = "";
		};
		win.find(".pick").hidden = false;
	}

	for (const icon of document.querySelectorAll("nav a")) {
		icon.onclick = () => {
			icon.classList.add("selected");
			setTimeout(() => icon.classList.remove("selected"), 250);
		};
	}

	const holdsFiles = e => e.dataTransfer?.types.includes("Files");
	const highlight = win => windows.forEach(w => w.element.classList.toggle("dragging", w === win));
	const nearest = e => {
		const distance = ({ element }) => {
			const { top, bottom } = element.getBoundingClientRect();
			return Math.max(top - e.clientY, e.clientY - bottom, 0);
		};
		return windows.reduce((a, b) => distance(b) < distance(a) ? b : a);
	};
	addEventListener("dragover", e => {
		if (!holdsFiles(e)) return;
		e.preventDefault();
		e.dataTransfer.dropEffect = "copy";
		highlight(nearest(e));
	});
	addEventListener("dragleave", e => { if (!e.relatedTarget) highlight(null); });
	addEventListener("drop", e => {
		if (!holdsFiles(e)) return;
		e.preventDefault();
		highlight(null);
		take(e.dataTransfer.files, nearest(e));
	});
})();
