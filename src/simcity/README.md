<!-- Copyright (C) 2026 Neil Rackett -->

# SimCity

![SimCity](../../docs/images/hero-simcity.png)

SimCity Remastered, by [Neil Rackett](https://neilrackett.com/atarist).

## Introduction

This is SimCity for the Atari ST (1989) upgraded to support any VDI
screen mode with 16 or more colours and at least 320×200 pixels, including:

- 16 colours (4 bitplanes): ST low, **TT medium**, the Falcon's 16 colour modes
- 256 colours (8 bitplanes): **TT low**, the Falcon's 256 colour modes
- Falcon true colour (16 bit pixels)

On bigger screens it makes use of the space:

- the city window opens maximised, with the map filling the screen (72×51 tiles
  at 640×480, against 32×19 on an ST), and can be resized to anything in between
- the title and scenario screens appear in a window on the desktop
- the first menu reads "SimCity" instead of the Atari logo

It's a single, standalone `SIMCITY.PRG` that runs from your hard disk or a
floppy, so the original's loader and packed `SIMCITY.DAT` aren't needed.

## Making it

Open [`docs/index.html`](../../docs/index.html) at the top of the repo and drop your
own disk, as an `.st` image, onto its SimCity window. It gives you a floppy image
and a hard disk folder. There's nothing to install and nothing is uploaded, and
the page contains none of the game, only the patches to it, which are made
here.

| File          | Description                                                            |
| ------------- | ---------------------------------------------------------------------- |
| `SIMCITY.PRG` | the patched game (replaces the disk's 444-byte loader + `SIMCITY.DAT`) |
| `SIMCITY.RSC` | the disk's resource file with an updated wrong-resolution alert        |
| `*.PSN`       | the eight scenario cities, copied unchanged                            |

## Playing it

1. On a TT or Falcon, set the desktop to the screen mode you want
   (_Options → Set Preferences_ on a TT, _Options → Set Video_ on a Falcon).
2. Run `SIMCITY.PRG` from the desktop.

## System requirements

- Atari ST, STE, TT or Falcon, in a screen mode with 16 or more colours and at
  least 320×200 pixels
- Monochrome and 4 colour modes, and graphics cards that don't lay out their
  pixels like the TT and Falcon, get an alert saying the game needs a mode with
  16 or more colours

Tested in Hatari on a TT (TOS 3.06), a Falcon (TOS 4.04) and an ST or STE
(TOS 1.04, 1.62 and 2.06), but not yet on real hardware.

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

## Files

- `tools/build.py` - makes the patches, with every one documented inline
- `tools/stdisk.py` - reads files from `.ST` disk images (FAT12)
- `tools/jamdepack.py` - JAM Packer 1.1 (Bytekiller-style) depacker
- `tools/prg.py` - reads and patches TOS programs, with their relocation tables
- `tools/asm68k.py` - a small 68000 encoder for the new code
