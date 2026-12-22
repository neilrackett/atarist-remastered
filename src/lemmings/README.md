<!-- Copyright (C) 2026 Neil Rackett -->

# Lemmings and Holiday Lemmings

The new launcher, `LEMMINGS.PRG`, that the web page puts in Lemmings for the
Atari ST (1991, the Replicants / ST Amigos disk). It runs the game from a hard
disk, or from a floppy in 1MB, with the Amiga's sound effects on machines with
DMA sound, and skips the cracktro, trainer and level prompt. Holiday Lemmings
uses the same launcher.

## Building

Run `make` here after a change to `lemmhd.s`. It rebuilds the two scripts that
have the launcher in them for the page, `docs/lemmings/launcher.js` and
`docs/holiday-lemmings/launcher.js`, which are checked in.

It needs `stcmd` from atarist-toolkit-docker for vasm, and Python 3, but none of
the game's own files: the crack's launcher, which ours still needs, is left out,
and the page takes it from the user's disk.

## How it works

The crack loads the start of the game through TOS, but the game then takes
over the machine and loads the rest with its own floppy loaders, which wait
for drive A: forever on a hard disk. `LEMMINGS.PRG` reads all the game files
into RAM above 1MB while TOS is still running, then points those loaders at a
small file server that copies from there instead. With DMA sound, it also
patches the game's sound routine to play the Amiga samples.

From a floppy that would be a long wait, and it needs 2MB. So there the
launcher puts only the samples and the file server in RAM, at the top of
memory in a 1MB machine, and the server reads the game's files from the disk
itself when they are asked for.
The crack's own loaders can't be left to do that: they count on a disk of 10
sectors a track, and with the samples the files need one of 11. The game
writes to nothing above 512K but one small block just above it, so the top of
a 1MB machine is free.

On a TT, TOS keeps the 68030's memory map in RAM at $700, where the game
loads its intro, so the launcher moves it up beside the file server first.
It also stops the game setting the ST's sync mode, which switches a TT's
picture off, so the game's 50/60Hz key does nothing there.

The launcher checks the bytes everywhere it patches first: if they aren't
what it expects (a different release of the crack) it stops with a message,
and if the sound patches don't match, the game keeps its YM sounds. The
details are documented in `lemmhd.s`.

### Holiday Lemmings

Assembled with `HOLIDAY` defined, the same launcher runs the Amiga's Christmas
and Holiday Lemmings, which are new levels, pictures, text and tunes for this
game. The web page takes those from the Amiga disks. The pictures and text go in
`HOLIDAY.DAT`, with a list of where in the game they go, and the launcher applies it just
before the game starts. `docs/holiday-lemmings/`, at the top of the repo, makes
everything but the launcher, so there is no folder for this one here.

It skips the intro, which is about the original game: the boot program unpacks
the game's `CODE` where it would have put the intro's, so neither `AIN` nor
`INTROPAR.T2` is needed. The Amiga disks don't have the drowning and trap
sounds, so for those it plays the ST's own effect, or none.

Quit, on its menu, goes back to the desktop. Before the game starts the
launcher copies the memory below itself, which is everything TOS, the drivers
and the accessories have there, to just above the game, and notes the hardware
settings the game changes; Quit puts them all back and ends the program. In a
1MB machine with a lot loaded there may be no room for the copy, and then Quit
restarts the machine instead.

## Notes

- Deleting `SAMPLES.DAT` brings back the ST's own YM sound effects.
- On a Mega STE the game runs at whatever speed the control panel is set to. On
  a TT it runs with the 68030's caches off.

## Files

- `lemmhd.s` - the launcher source
- `tools/mkweb.py` - puts the launcher in a script for the page
