#!/usr/bin/env python3
# Copyright (C) 2026 Neil Rackett

"""Writes the two generated parts of the TT patch from the game itself.

    mktt.py L2RD OUTDIR
    mktt.py --check-sources L2RD OUTDIR
    mktt.py --check L2RD OUTDIR

OUTDIR/tt_lifted.s  the game's play area drawing routines, lifted out of
                    its code and changed to draw a 640 pixel wide screen
OUTDIR/tt_sites.s   everywhere the game is patched: the address, the bytes
                    that must be there, and what replaces them

The game is the file L2 on the disk, unpacked: it loads at $1000. Both
files are included by tt.s, where the names they use are defined.

--check-sources writes each lifted routine unchanged, as
OUTDIR/check_*.s, to assemble at its own address; --check compares the
check_*.bin files that makes with the game. They must be the same.

The game draws to a screen of 160 bytes a line through $1EA(a5), its back
buffer. A lifted routine draws 320 bytes a line through tt_win instead,
which is the top left of the level's window in our back buffer, and clips
to tt_vw by tt_vh where the game had 320 by 160. A line offset no longer
fits a word, so the sums that make one are done as longs.
"""
import os
import sys

import l2disk
import lift68k

BASE = 0x1000


# ---- the changes, by address ----------------------------------------------

def stride(reg):
    """mulu.w #$a0,<reg>: a row's offset, 320 bytes a line"""
    return (f'mulu.w #$a0,{reg}', [f'muls.w\t#320,{reg}'])


def add_x(x, y):
    """add.w <x>,<y>: add the column's offset to the row's, as a long"""
    return (f'add.w {x},{y}', [f'ext.l\t{x}', f'add.l\t{x},{y}'])


def to_long(text):
    """adda.w dN,aN -> adda.l"""
    return (text, [text.replace('adda.w', 'adda.l', 1).replace(' ', '\t', 1)])


def win(text, reg):
    """the game's back buffer -> the window in ours"""
    return (text, [f'movea.l\ttt_win,{reg}'])


def next_line(reg, step):
    """lea $90(aN),aN and friends: to the same column a line down"""
    return (f'lea ${step:x}({reg}),{reg}', [f'lea\t{step + 160}({reg}),{reg}'])


def row(mul, add, load, addr, screen, reg):
    """the four places that find a sprite's row and column on the screen"""
    return {mul: stride('d1'), add: add_x('d0', 'd1'),
            load: win(f'movea.l {screen},{reg}', reg), addr: to_long(f'adda.w d1,{reg}')}


# The sprite routine's clipped modes: 0 draws through a mask, 2 doesn't.
BLIT0 = {
    **row(0x14896, 0x148a4, 0x148a6, 0x148aa, '$1ea(a5)', 'a6'),
    0x1491a: next_line('a6', 0x90),
    0x1497e: next_line('a6', 0x90),
    0x149dc: next_line('a6', 0x98),
}
BLIT2 = {
    **row(0x14b44, 0x14b52, 0x14b54, 0x14b58, '$1ea(a5)', 'a6'),
    0x14bb2: next_line('a6', 0x90),
    0x14bfa: next_line('a6', 0x90),
    0x14c44: next_line('a6', 0x98),
}
# The lemmings: the walkers and the rest, then the ones with a tool.
LEM1 = {
    **row(0x14f7e, 0x14f88, 0x14f8a, 0x14f8e, '$2c(a4)', 'a3'),
    0x14fd8: next_line('a3', 0x90),
    **row(0x14ff2, 0x14ffc, 0x14ffe, 0x15002, '$2c(a4)', 'a3'),
    0x15042: next_line('a3', 0x90),
    **row(0x1505c, 0x15066, 0x15068, 0x1506c, '$2c(a4)', 'a3'),
    0x150a4: next_line('a3', 0x98),
}
LEM2 = {
    **row(0x1518a, 0x15194, 0x15196, 0x1519a, '$2c(a4)', 'a3'),
    0x151c4: next_line('a3', 0x98),
    **row(0x151f6, 0x15200, 0x15202, 0x15206, '$2c(a4)', 'a3'),
    0x15244: next_line('a3', 0x90),
}

# An exploding lemming's 80 specks.
SPECKS = {
    0x1534c: win('movea.l $1ea(a5),a2', 'a2'),
    0x15368: ('cmpi.w #$140,d3', ['cmp.w\ttt_vw,d3']),
    0x15376: ('cmpi.w #$a0,d4', ['cmp.w\ttt_vh,d4']),
    0x15384: stride('d4'),
    0x15390: add_x('d3', 'd4'),
    0x15394: to_long('adda.w d4,a3'),
}
# Lines of single pixels: ropes, chains, the archer's and thrower's aim.
LINES = {
    0x54ce: ('suba.w #$a0,a1', ['suba.w\t#320,a1']),
    0x54e8: ('suba.w #$a0,a1', ['suba.w\t#320,a1']),
    0x55c8: ('suba.w #$a0,a1', ['suba.w\t#320,a1']),
    0x5534: ('adda.w #$a0,a1', ['adda.w\t#320,a1']),
    0x556a: ('adda.w #$a0,a1', ['adda.w\t#320,a1']),
    0x558a: ('adda.w #$a0,a1', ['adda.w\t#320,a1']),
    0x561c: win('movea.l $1ea(a5),a1', 'a1'),
    0x5660: ('move.w #$140,d4', ['move.w\ttt_vw,d4']),
    0x5664: ('move.w #$9f,d5', ['move.w\ttt_vh,d5', 'subq.w\t#1,d5']),
    0x5686: ('muls.w #$a0,d2', ['muls.w\t#320,d2']),
    0x5692: add_x('d3', 'd2'),
    0x5694: to_long('adda.w d2,a1'),
}
# One pixel of the trail shown while the game is paused.
DOT = {
    0x141e6: ('addi.w #$140,d6', ['add.w\ttt_vw,d6']),
    0x141fa: ('addi.w #$a0,d6', ['add.w\ttt_vh,d6']),
    0x14204: win('movea.l $1ea(a5),a3', 'a3'),
    0x14224: ('mulu.w #$a0,d6', ['mulu.w\t#320,d6']),
    0x14228: to_long('adda.w d6,a3'),
}

#           name          from     to       changes
LIFTED = (('tt_blit0', 0x1486c, 0x149f4, BLIT0),
          ('tt_blit2', 0x14b1a, 0x14c58, BLIT2),
          ('tt_lem1', 0x14e1a, 0x150c8, LEM1),
          ('tt_lem2', 0x150c8, 0x1524e, LEM2),
          ('tt_specks', 0x15318, 0x154fc, SPECKS),
          ('tt_lines', 0x53fa, 0x56b0, LINES),
          ('tt_dot', 0x141da, 0x1423a, DOT))

# ---- where the game is patched ---------------------------------------------
# (address, length, what replaces it). The length is checked when the
# file is assembled, and the bytes the game has there when it starts.

# Put in once, when the game has loaded: the ways into and out of a level.
HOOKS = (
    (0x4802, 6, ['jmp\ttt_enter']),              # screen mode 0: a level
    (0x473a, 6, ['jsr\ttt_leave_d0_title']),     # the other screen modes
    (0x4768, 6, ['jsr\ttt_leave_d0']),
    (0x479c, 6, ['jsr\ttt_leave_d0']),
    (0x47d0, 6, ['jsr\ttt_leave_a0']),
    (0x4842, 6, ['jsr\ttt_leave_d0']),
)
# Put in while a level is on screen and taken out again after it, so the
# menus run the game's own code.
LEVEL = (
    (0x56bc, 6, ['jmp\ttt_bg']),                 # the level, every frame
    *((start, 6, [f'jmp\t{name}']) for name, start, _, _ in LIFTED),
    (0x4a86, 6, ['jmp\ttt_mouse']),              # the pointer, every VBL
    (0x42d6, 6, ['jsr\ttt_button']),             # the left button
    (0x11bc0, 6, ['jmp\ttt_edges']),             # scroll at the screen's edges
    (0x3ada, 6, ['jmp\ttt_flip']),               # show the finished frame
    (0x497a, 6, ['jsr\ttt_vbl']),                # Timer B: stopped each VBL
    (0x4982, 2, ['dc.w\tSPLIT/2']),              #   and counts to half way
    (0x3db2, 2, ['dc.w\tPLAY_H']),               # where the panel starts,
    (0x3dce, 2, ['dc.w\tPLAY_H']),               #   for the pointer
    (0x40de, 2, ['dc.w\tPLAY_H']),
    (0x4396, 2, ['dc.w\tPLAY_H-8']),
    (0x5c44, 4, ['moveq\t#19,d7', 'moveq\t#19,d6']),  # tiles to refresh: set
)                                                     #   for each level


def sites(image):
    out = []
    n = 0
    for flag, group in ((1, HOOKS), (0, LEVEL)):
        for address, length, new in group:
            was = image[address - BASE:address - BASE + length]
            out.append(f'\tdc.l\t${address:x}')
            out.append(f'\tdc.w\t{length},{flag}')
            out.append('\tdc.b\t' + ','.join(f'${b:02x}' for b in was))
            out.append(f'site{n}:')
            out += [f'\t{line}' for line in new]
            out.append(f'\tifne\t*-site{n}-{length}')
            out.append(f'\tfail\tthe patch at ${address:x} is not {length} bytes')
            out.append('\tendc')
            n += 1
    out.append('\tdc.l\t0')
    return out


def check_sources(image, outdir):
    """Writes each lifted routine unchanged, to assemble where it came from."""
    for name, start, end, _ in LIFTED:
        with open(os.path.join(outdir, f'check_{name}.s'), 'w') as f:
            f.write('\n'.join(lift68k.original(image, BASE, start, end)) + '\n')


def check(image, outdir):
    """Compares those, assembled, with the game. -> how many differ"""
    wrong = 0
    for name, start, end, _ in LIFTED:
        built = open(os.path.join(outdir, f'check_{name}.bin'), 'rb').read()
        same = built == image[start - BASE:end - BASE]
        print(f'{name}: ${start:x}-${end:x} {"the same" if same else "DIFFERENT"}')
        wrong += not same
    return wrong


def main():
    mode = sys.argv[1] if sys.argv[1].startswith('--') else ''
    disk, outdir = sys.argv[-2:]
    image = l2disk.game(disk)
    os.makedirs(outdir, exist_ok=True)
    if mode == '--check-sources':
        return check_sources(image, outdir)
    if mode == '--check':
        sys.exit(check(image, outdir))
    lifted = ['; Generated by tools/mktt.py from the game: see there.']
    for name, start, end, edits in LIFTED:
        lifted.append('')
        lifted.append(f'{name}:\t\t\t; ${start:x}')
        lifted += lift68k.lift(image, BASE, start, end, edits)
    with open(os.path.join(outdir, 'tt_lifted.s'), 'w') as f:
        f.write('\n'.join(lifted) + '\n')
    with open(os.path.join(outdir, 'tt_sites.s'), 'w') as f:
        f.write('; Generated by tools/mktt.py from the game: see there.\n')
        f.write('\n'.join(sites(image)) + '\n')


if __name__ == '__main__':
    main()
