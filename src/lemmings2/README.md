<!-- Copyright (C) 2026 Neil Rackett -->

# Lemmings 2: The Tribes

![Lemmings 2](../../docs/images/hero-lemmings2.png)

Lemmings 2 in TT medium resolution, by [Neil Rackett](https://neilrackett.com/atarist).

## Introduction

This is Lemmings 2: The Tribes for the Atari ST (1993), in PP's hard disk
version, upgraded to play its levels in TT medium resolution on a TT:

- a level fills the 640×480 screen at one screen pixel to each of the game's,
  so you see four times as much of it: 640×440 of the level, against 320×160
- most levels fit on the screen whole, so they don't scroll at all; one that
  is smaller than the screen sits in the middle of it
- the tools are under the middle of the level, as they were, in their own
  colours
- the titles, the map and the screens between levels are as they were, in
  ST low

On any other machine it plays as PP's version does, in ST low. On every
machine it goes straight to the game: PP's screen of text about the machine,
which waited for a key, is skipped.

## Making it

Open [`docs/index.html`](../../docs/index.html) at the top of the repo and drop
`START.TOS` and `L2RD` from your own copy of PP's hard disk version onto its
Lemmings 2 window. It gives you a hard disk folder with those two, unchanged,
and `LEMMING2.PRG`, whose source is here. There's nothing to install and nothing
is uploaded, and the page contains none of the game: the routines
`LEMMING2.PRG` needs are copied from your own.

The rest of PP's version is left out, as the game plays without it: GameX's tool
(`GXUT260.PRG` and `GXSPE`), a picture PP's loader shows first on an ST, STE
or Falcon (`LEMMING2.PCH`), and PP's notes (`README.TXT`).

## Playing it

Run `LEMMING2.PRG` from the desktop, in any resolution. Reset the machine to
quit.

Holding a Shift key down as `LEMMING2.PRG` starts plays the whole game in
ST low on a TT too.

In a level, the view scrolls when you push the pointer against an edge of
the screen, as before; the bottom edge is now below the tools. A click
outside the level and the tools does nothing.

## System requirements

- For TT medium: an Atari TT with a colour monitor, 2MB of ST RAM and 800K
  of TT RAM free, or 4MB of ST RAM
- Otherwise, as PP's version: an Atari ST, STE, Mega STE, TT or Falcon with
  2MB or more, and little of the low memory in use (a clean boot, and a
  hard disk driver with a small cache)

F9 is GameX's key in PP's version: it leaves the game for the desktop with
its state in memory, for GameX's tool to save or carry on from. In TT medium
F9 does nothing, as that state would be kept in the memory the bigger
screens use. In ST low it is as PP made it, but the tool isn't in
the folder the page makes: copy `GXUT260.PRG` and `GXSPE` there from PP's version if you
want it.

The skipped screen was also the way to PP's settings for a Mega STE's speed
and a Falcon's or TT's caches (M). Those now stay as the machine has them
when the game starts.

Tested in Hatari as a TT (TOS 3.06) with 2MB of ST RAM and 4MB of TT RAM,
but not yet on a real TT. The tools get their colours from a Timer B
interrupt 440 lines down the screen: Hatari 2.6.1 counts 200 lines a frame
on a TT and has one palette for the whole picture, so there the tools are
in the level's colours. [This fork](https://github.com/neilrackett/hatari)
counts them as a TT does.

## Building

| Command      | Description                                                      |
| ------------ | ---------------------------------------------------------------- |
| `make`       | Rebuilds `docs/lemmings2/launcher.js`, which is checked in       |
| `make check` | Proves the game's routines are lifted out of it without a change |
| `make clean` | Removes `build/`                                                 |

Building needs `L2RD` from PP's hard disk version of the game, which isn't in the
repo: put it in `disk/` here, which git ignores. It also needs `stcmd` from
atarist-toolkit-docker for vasm, and Python 3 with capstone
(`pip3 install capstone`).

## How it works

PP's `START.TOS` reads the whole disk (`L2RD`) into RAM at 1MB, takes over
the machine and runs the game with its disk reads pointed at that copy. On
any machine, `LEMMING2.PRG` loads `START.TOS` itself and changes its loader
before it runs, to leave out its screen of text. On a TT it changes more: the
disk goes into TT RAM, which leaves ST RAM above 1MB for two 640×480 screens,
and the game is patched once it has unpacked.

The game draws each frame of a level from scratch: it copies the part of the
level in view to its back screen, draws the lemmings and everything else on
top, and swaps screens. Its screens are 160 bytes to the line, and that is
built into every routine that draws. So the routines that draw the level and
what's in it are lifted out of the game by `tools/mktt.py`, changed to draw
320 bytes to the line into a window of any size, and assembled into
`LEMMING2.PRG`; the game is patched to call those while a level is on
screen, and put back as it was when the level ends. The panel isn't touched:
the game goes on drawing it into its own 320×200 screens, and its 40 lines
are copied under the level with each frame.

How big a level is comes from the scroll limits in its header, which are
moved to suit a bigger view. The pointer is drawn on the new screen and the
game is told where it is in its own terms, as a place in the level's window
or a place in the panel.

Everything is checked first: `LEMMING2.PRG` only changes a `START.TOS` and a
loader it recognises, and the game is only patched if every byte it replaces
is what it expects. If not, the game plays in ST low as before. The details
are in `tt.s` and `lemm2tt.s`.

## Files

- `lemm2tt.s` - the launcher
- `tt.s` - the TT code: the screens, the window, the pointer, the panel
- `tools/mktt.py` - lifts the game's drawing routines and lists its patches
- `tools/lift68k.py` - turns 68000 code back into source that can be changed
- `tools/l2disk.py` - reads files from `L2RD` and unpacks them (RNC)
- `tools/mkweb.py` - puts the launcher in a script for the page, without the
  game's code
