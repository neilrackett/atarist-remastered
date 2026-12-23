# Atari ST Remastered

![Lemmings](docs/images/hero-lemmings.webp)

A collection of classic Atari ST games remastered by [Neil Rackett](https://neilrackett.com/atarist) to add new sounds, make them faster, prettier, hard drive installable and generally better all around.

| Game             | What's new                                                                                 | Notes                 |
| ---------------- | ------------------------------------------------------------------------------------------ | --------------------- |
| Holiday Lemmings | Up to 72 levels of Xmas and Holiday Lemmings finally make their way from Amiga to Atari ST | From your Amiga disks |
| Lemmings         | The Amiga's sound effects on an STE, and runs from your hard drive                         |                       |
| Lemmings 2       | TT medium resolution, so you see up to four times as much of your Tribe                    |                       |
| SimCity          | Any screen mode with 16 or more colours, on a TT or Falcon too                             | Coming soon!          |

## Making them in your browser

Open [`docs/index.html`](docs/index.html). It has a window for each game: drop
your own disks or files onto it and it gives you the finished game to download,
as a folder for your hard disk and, except for Lemmings 2, a floppy image.

There's nothing to install and nothing is uploaded. The page is only HTML, CSS
and JavaScript, so it works straight from the folder, or from any web host that
can serve files. It contains none of the games.

- `page.js` runs the windows
- `shared.js` reads disk images, unpacks files and writes floppy images and zips
- `holiday-lemmings/`, `lemmings/`, `lemmings2/` and `simcity/` make each game.
  `launcher.js` and `patches.js` in those are the new Atari code that goes into
  it. `holiday-lemmings/menu.js` redraws the Amiga's menus at the ST's size,
  and `holiday-lemmings/music.js` arranges its tunes for the ST's sound chip
- `images/` has the parts of a GEM window and its icons
- `fonts/` has its lettering, the ST's own system font, made from
  [Atarist](https://github.com/ntwk/atarist-font) by ntwk, and that font's BSD
  licence. The icons' names are in its 6x6 one, made from
  [EmuTOS](https://github.com/emutos/emutos/blob/da335d493645ed505a682576fe688654374a5215/bios/fnt_st_6x6.c)'s
  copy, which is under the GPL. `mkfont.py` made both

## Changing the Atari code

You only need this to change what the games themselves do. `launcher.js` and
`patches.js` are checked in, so the page needs no build.

Their sources are in [`src/`](src), in a folder for each game with a README of
its own. Holiday Lemmings uses Lemmings' launcher, so it's in
[`src/lemmings/`](src/lemmings). After a change, `make` in the game's folder
rebuilds its script, or in `src/` all of them. Each README says what that needs,
which for some is the game's own files: those aren't in the repo.

| Folder           | Makes                                                               |
| ---------------- | ------------------------------------------------------------------- |
| `src/lemmings/`  | `docs/lemmings/launcher.js` and `docs/holiday-lemmings/launcher.js` |
| `src/lemmings2/` | `docs/lemmings2/launcher.js`                                        |
| `src/simcity/`   | `docs/simcity/patches.js`                                           |
