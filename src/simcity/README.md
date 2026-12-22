<!-- Copyright (C) 2026 Neil Rackett -->

# SimCity

The patches that the web page puts in SimCity for the Atari ST (1989), to run it
in any VDI screen mode with 16 or more colours and at least 320×200 pixels: 4 or
8 bitplanes (ST low, TT medium, TT low, the Falcon's 16 and 256 colour modes) or
Falcon true colour. The city window opens maximised and can be resized, and the
title and scenario screens appear in a window on bigger screens. The result is
one standalone `SIMCITY.PRG`, without the original's loader and packed
`SIMCITY.DAT`.

## Building

Run `make` here after a change to the patches. It rebuilds
`docs/simcity/patches.js`, which is checked in.

It needs Python 3 and an image of the 1989 Maxis disk, which isn't in the repo:
put it in `disk/` here, which git ignores, as `simcity.st`.

## How it works

On the disk, `SIMCITY.PRG` is a cracker's loader that runs `SIMCITY.DAT`, the
real game packed with the JAM Packer, and removes the copy protection once it
has unpacked itself. The unpacker reads a hardware register at an address that
only works on a 24-bit address bus, so the disk version crashes on a TT.

`tools/build.py` reads the disk image, unpacks the game and applies the crack's
patches, then its own: the resolution check, the routine that copies the game's
off-screen graphics to the screen, a map buffer big enough for any window size,
a converting copy for 256 colours and true colour, and the palette set through
the VDI so GEM's colours follow the game's. Each patch is documented in
`tools/build.py`.

## Notes

- Monochrome and 4 colour modes, and graphics cards that don't lay out their
  pixels like the TT and Falcon, get an alert saying the game needs a mode with
  16 or more colours. The alert is the game's own, reworded in `SIMCITY.RSC`.
- Tested in Hatari on a TT (TOS 3.06), a Falcon (TOS 4.04) and an ST or STE
  (TOS 1.04, 1.62 and 2.06), but not yet on real hardware.

## Files

- `tools/build.py` - makes the patches, with every one documented inline
- `tools/stdisk.py` - reads files from `.ST` disk images (FAT12)
- `tools/jamdepack.py` - JAM Packer 1.1 (Bytekiller-style) depacker
- `tools/prg.py` - reads and patches TOS programs, with their relocation tables
- `tools/asm68k.py` - a small 68000 encoder for the new code
