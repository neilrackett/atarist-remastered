#!/usr/bin/env python3
# Copyright (C) 2026 Neil Rackett

"""Make the patches that let SimCity for the Atari ST run in any resolution, for the web page.

usage: build.py FLOPPY.ST WEB_SCRIPT

Reads the game straight off the original .ST floppy image.  On the disk, SIMCITY.PRG is a
444 byte loader that runs SIMCITY.DAT, the real program packed with JAM Packer 1.1.  The
patches are made to that program, unpacked, and each checks what it replaces.

The web script has only the patches, with none of the game: docs/simcity/simcity.js puts
them in the game from the user's disk, to make a single standalone SIMCITY.PRG (no loader /
SIMCITY.DAT needed) and a SIMCITY.RSC with an updated "wrong resolution" alert.

The result runs in any mode with 16 or more colours and at least 320x200 pixels: 4 or 8
interleaved bitplanes (ST low, TT medium, TT low, the Falcon's 16 and 256 colour modes) or
Falcon true colour.
"""
import sys, struct, hashlib, base64, json
from prg import PRG
from asm68k import *
from stdisk import STDisk
import jamdepack

# what the patches are made from, on the original floppy (SHA-1)
DISK_FILES = {
    'SIMCITY.DAT': '8fc994a884b7717b082fc32cd4b00bd979b74578',     # packed game
    'SIMCITY.RSC': 'eb6915f28fb9ebf3805a561ea51491cd5ac00d2c',
}

image, script = sys.argv[1:]

disk = STDisk(image).files()
for name, sha1 in DISK_FILES.items():
    assert name in disk, f"{name} isn't on the disk"
    assert hashlib.sha1(disk[name]).hexdigest() == sha1, f"{name} on the disk is not the expected version"
dat = disk['SIMCITY.DAT']
rsc = disk['SIMCITY.RSC']

# --------------------------------------------------------------------------
# 0. depack SIMCITY.DAT -> original PRG image
# --------------------------------------------------------------------------
tlen = struct.unpack('>I', dat[2:6])[0]
unpacked = jamdepack.depack(dat[28:28 + tlen])
p = PRG(unpacked + b'\0')     # the packer dropped the reloc table terminator
assert (p.tlen, p.dlen, p.blen) == (0x13b26, 0x29e00, 0x1c712), "unexpected input"
OLD_END = p.data_end            # $3d926 : start of BSS in the original layout

# --------------------------------------------------------------------------
# 1. crack patches (previously applied at runtime by the SIMCITY.PRG loader)
# --------------------------------------------------------------------------
p.patch(0xb264, b'\x4e\x71', expect=b'\x66\x52')
p.patch(0xb2e0, b'\x4e\x71', expect=b'\x66\x0a')
p.patch(0xb270, b'\x00\x00', expect=b'\x00\x07')
p.patch(0xb1e0, b'\x00\x00', expect=b'\x00\x07')

# --------------------------------------------------------------------------
# 2. append our own chunk (variables + code) at the end of the data segment
# --------------------------------------------------------------------------
CHUNK = 0x1800
base = p.append_data(CHUNK)
def M(a):
    """map an original-layout address to the new layout (BSS moved up by CHUNK)"""
    return a + CHUNK if a >= OLD_END else a

BPL, SCRW, SCRH = base + 0, base + 2, base + 4    # bytes per line, screen width, height
MAXTROWS = base + 6         # map view: most tile rows the buffer holds
BUFPTR = base + 8           # map view buffer (Malloc'd)
TITLEWIN = base + 12        # handle of the title / scenario window, 0 if none
TITLEMFDB = base + 14       # MFDB of the picture in that window (pixels 0/15 swapped), 0 if none
PLANES = base + 18          # screen bitplanes: 4, 8 (interleaved) or 16 (Falcon true colour)
CODE = base + 0x20
assert PLANES + 2 <= CODE, 'chunk variables overlap the code'

# The main window's map view is rendered into an off-screen buffer.  The original buffer is
# 256x152 pixels with a 128 byte pitch, fixed in BSS.  Now it is MAPBUF_W pixels wide (the
# whole map is 120 tiles of 8 pixels) and as many rows as the screen has, so the window can
# be resized to anything the screen allows.
MAPBUF_W = 960
MAPBUF_PITCH = MAPBUF_W // 2              # bytes per row (4 planes)
MAX_VIEW_W, MAX_VIEW_H = 118, 99          # tiles; the scroll bar maths divides by 120-w, 100-h
MAP_MFDB = 0x2cb6c          # MFDB of the map view buffer (data)
MAPTREE = 0x2cba8           # main window object tree (data)
def OB(n, field):
    return MAPTREE + 24 * n + {'type': 6, 'spec': 12, 'x': 16, 'y': 18, 'w': 20, 'h': 22}[field]
DESK = 0x430e8              # desktop work area GRECT from wind_get(0, WF_WORKXYWH) (BSS)
WIND_CREATE = 0x1356a       # wind_create() binding

# original-layout addresses of interest
WORK_OUT = 0x43436          # v_opnvwk work_out[] (BSS)
PHYS = 0x4310a              # Physbase() result (BSS)
SCRCLIP = 0x27e00           # GRECT {0,0,320,200} used by the USERDEF draw routine (data)
NEWDESK = 0x27de8           # custom desktop OBJECT (G_BOX 320x200) (data)
TITLE_TREES = (0x1dba4, 0x27c44)   # title + scenario selection: USERDEF root 320x200
MSGBAR_TED = 0x2cb8c        # TEDINFO of the main window's message bar (data)
GRAF_MOUSE = 0x13400        # graf_mouse() binding

syms = dict(BPL=BPL, SCRW=SCRW, SCRH=SCRH, MAXTROWS=MAXTROWS, BUFPTR=BUFPTR, TITLEWIN=TITLEWIN, TITLEMFDB=TITLEMFDB, PLANES=PLANES)
a = Asm(CODE, syms)

# ---- NEWINIT: called in place of the "screen must be <= 320x200" check -----
# returns d0 = 0 if the screen is usable, 1 otherwise
a.label('NEWINIT')
a.movem_push([1, 2], [0, 1, 2])
a.dc_w(0xa000)                         # Line-A init: a0 = variable base
a.move('w', IND(0), D(0))              # PLANES: 4 or 8 interleaved bitplanes, or 16 bit
a.cmpi('w', 4, D(0)); a.bcc('eq', 'planesok', short=True)   # (Falcon) true colour
a.cmpi('w', 8, D(0)); a.bcc('eq', 'planesok', short=True)
a.cmpi('w', 16, D(0)); a.bcc('ne', 'bad')
a.label('planesok')
a.move('w', D(0), ABS('PLANES'))
# the main window's message bar is a 10 pixel high G_BOXTEXT using the system font; with a
# 16 pixel system font (TT medium etc.) the AES won't draw it, so use the small (8x8) font
a.cmpi('w', 8, DISP(-0x2e, 0))         # V_CEL_HT
a.bcc('le', 'fontok', short=True)
a.move('w', IMM(5), ABS(MSGBAR_TED + 12))
a.label('fontok')
a.move('w', DISP(-2, 0), D(2))         # V_BYTES_LIN
a.move('w', ABS(M(WORK_OUT)), D(0)); a.addq('w', 1, D(0))       # width
a.move('w', ABS(M(WORK_OUT + 2)), D(1)); a.addq('w', 1, D(1))   # height
a.cmpi('w', 320, D(0)); a.bcc('lt', 'bad')
a.cmpi('w', 200, D(1)); a.bcc('lt', 'bad')
a.move('w', D(0), ABS('SCRW'))
a.move('w', D(1), ABS('SCRH'))
a.mulu(ABS('PLANES'), D(0)); a.lsr('l', 3, D(0))   # at least width * planes / 8 bytes per line
a.cmp('w', D(0), D(2)); a.bcc('lt', 'bad')
a.move('w', D(2), ABS('BPL'))
a.move('w', ABS('SCRW'), D(0))
a.move('w', D(0), ABS(SCRCLIP + 4)); a.move('w', D(1), ABS(SCRCLIP + 6))
a.move('w', D(0), ABS(NEWDESK + 20)); a.move('w', D(1), ABS(NEWDESK + 22))
# centre the 320x200 title / scenario screens
a.subi('w', 320, D(0)); a.lsr('w', 1, D(0))
a.subi('w', 200, D(1)); a.lsr('w', 1, D(1))
for t in TITLE_TREES:
    a.move('w', D(0), ABS(t + 16)); a.move('w', D(1), ABS(t + 18))
# map view buffer: MAPBUF_W pixels wide, screen height rows (multiple of 8, at most 99 tiles)
a.move('w', ABS('SCRH'), D(0)); a.addq('w', 7, D(0)); a.andi('w', 0xfff8, D(0))
a.cmpi('w', MAX_VIEW_H * 8, D(0)); a.bcc('ls', 'rowsok', short=True)
a.move('w', IMM(MAX_VIEW_H * 8), D(0))
a.label('rowsok')
a.move('w', D(0), D(1)); a.lsr('w', 3, D(1)); a.move('w', D(1), ABS('MAXTROWS'))
a.move('w', D(0), ABS(MAP_MFDB + 6))                     # fd_h
a.move('w', IMM(MAPBUF_W), ABS(MAP_MFDB + 4))            # fd_w
a.move('w', IMM(MAPBUF_W // 16), ABS(MAP_MFDB + 8))      # fd_wdwidth
a.mulu(IMM(MAPBUF_PITCH), D(0))
a.move('l', D(0), PREDEC(7)); a.move('w', IMM(0x48), PREDEC(7)); a.dc_w(0x4e41)   # Malloc
a.addq('l', 6, SP)
a.tst('l', D(0)); a.bcc('eq', 'bad')
a.move('l', D(0), ABS('BUFPTR')); a.move('l', D(0), ABS(MAP_MFDB))
a.bsr('VDISAVE')                       # the VDI colours, to put back at exit
a.moveq(0, D(0))
a.bra('out', short=True)
a.label('bad')
a.moveq(1, D(0))
a.label('out')
a.movem_pop([1, 2], [0, 1, 2])
a.rts()

# ---- FILLROWS: d0.w = first screen row, d1.w = rows (> 0), d2.l = fill (0: pixel 0,
# -1: pixel 15); the caller hides the mouse
a.label('FILLROWS')
a.cmpi('w', 16, ABS('PLANES')); a.bcc('ne', 'fr_go', short=True)
a.lea(ABS('TCTAB'), A(1)); a.tst('l', D(2)); a.bcc('eq', 'fr_tc', short=True)
a.lea(DISP(30, 1), A(1))                                   # true colour: pixel 0 or 15's colour
a.label('fr_tc')
a.move('w', IND(1), D(2)); a.swap(D(2)); a.move('w', IND(1), D(2))
a.label('fr_go')
a.movea('l', ABS(M(PHYS)), A(0))
a.mulu(ABS('BPL'), D(0)); a.adda('l', D(0), A(0))
a.subq('w', 1, D(1))
a.label('fr_row')
a.move('w', ABS('BPL'), D(0)); a.lsr('w', 2, D(0)); a.subq('w', 1, D(0))
a.label('fr_col')
a.move('l', D(2), POSTINC(0)); a.dbra(D(0), 'fr_col')
a.dbra(D(1), 'fr_row')
a.rts()

def mouse(on):
    a.clr('l', PREDEC(7)); a.move('w', IMM(257 if on else 256), PREDEC(7))
    a.jsr(ABS(GRAF_MOUSE)); a.addq('l', 6, SP)

# ---- CLEARSCREEN: the whole screen black (pixel 0 in the title/scenario palettes)
a.label('CLEARSCREEN')
a.movem_push([0, 1, 2], [0, 1, 2])
mouse(False)
a.moveq(0, D(0)); a.move('w', ABS('SCRH'), D(1)); a.moveq(0, D(2)); a.bsr('FILLROWS')
mouse(True)
a.movem_pop([0, 1, 2], [0, 1, 2])
a.rts()

# ---- SWAP015 (a0 = MFDB): swap pixel values 0 and 15 in a 4 plane picture.  The title and
# scenario palettes have black at pixel 0, but GEM draws window frames and the mouse pointer
# with pixel 0 as "white" and 15 as "black"; in a window the pictures use palettes with
# entries 0 and 15 swapped (the title doesn't use 15), so their pixels are swapped too.
a.label('SWAP015')
a.movem_push([0, 1, 2, 3, 4, 5, 6], [0, 1])
a.movea('l', IND(0), A(1))
a.move('w', DISP(8, 0), D(5)); a.mulu(DISP(6, 0), D(5)); a.subq('w', 1, D(5))   # 16 pixel groups
a.label('sw_loop')
a.movem_w_load(A(1), [0, 1, 2, 3])
a.move('w', D(0), D(4)); a.or_('w', D(1), D(4)); a.or_('w', D(2), D(4)); a.or_('w', D(3), D(4))
a.not_('w', D(4))                                          # pixels == 0
a.move('w', D(0), D(6)); a.and_('w', D(1), D(6)); a.and_('w', D(2), D(6)); a.and_('w', D(3), D(6))
a.or_('w', D(6), D(4))                                     # | pixels == 15
for _ in range(4):
    a.eor('w', D(4), POSTINC(1))
a.dbra(D(5), 'sw_loop')
a.movem_pop([0, 1, 2, 3, 4, 5, 6], [0, 1])
a.rts()
# the window palettes are the game's own colours, so only their places are here: the page
# makes them, with entry 0 white and entry 15 what entry 0 was, which is black
palettes = []               # (where, the game's palette it's made from)
def winpal(pal_off, label):
    palettes.append((a.pc, pal_off))
    a.label(label); a.ds(32)
winpal(0x13b64, 'TITLEPAL')         # title: pixel 15 unused, so entry 0 becomes white
winpal(0x1dc04, 'SCENPAL')          # scenarios: entry 15 was white already

# ---- TITLEOPEN (a0 = object tree, a1 = palette for window mode): before the title / scenario picture (320x200) is drawn.
# On a screen of at least 400x300 the picture goes in a window on the desktop; otherwise
# (ST low) the screen is cleared to black as before.
FORM_DIAL, WIND_OPEN, WIND_CLOSE, WIND_DELETE, WIND_SET = 0x131fa, 0x13572, 0x1357a, 0x13582, 0x1358a
WCALC = 0x938               # wind_calc helper: (type, kind, GRECT *in, GRECT *out)
WIN_NAME = 1 | 8            # window kind: title bar, movable (TITLEDO handles WM_MOVED)
a.label('TITLEOPEN')
a.movem_push([0, 1, 2], [0, 1, 2, 3])
a.movea('l', A(0), A(3))
a.cmpi('w', 400, ABS('SCRW')); a.bcc('lo', 'to_full')
a.cmpi('w', 300, ABS('SCRH')); a.bcc('lo', 'to_full')
#   picture pixels 0 <-> 15 and the matching palette (Setpalette)
a.movea('l', DISP(12, 3), A(0)); a.movea('l', DISP(4, 0), A(0))   # root ob_spec -> USERBLK -> MFDB
a.move('l', A(0), ABS('TITLEMFDB')); a.bsr('SWAP015')
a.movea('l', A(1), A(0)); a.bsr('SETPALETTE')
#   the menu bar strip still shows what TOS left there: paint an empty bar
mouse(False)
a.moveq(0, D(0)); a.move('w', ABS(M(DESK + 2)), D(1)); a.subq('w', 1, D(1)); a.bcc('le', 'to_nobar')
a.moveq(0, D(2)); a.bsr('FILLROWS')
a.move('w', ABS(M(DESK + 2)), D(0)); a.subq('w', 1, D(0)); a.moveq(1, D(1)); a.moveq(-1, D(2)); a.bsr('FILLROWS')
a.label('to_nobar')
mouse(True)
#   repaint the desktop: form_dial(FMD_FINISH, 0,0,0,0, 0,0,SCRW,SCRH)
a.move('l', ABS('SCRW'), PREDEC(7)); a.clr('l', PREDEC(7)); a.clr('l', PREDEC(7)); a.clr('l', PREDEC(7))
a.move('w', IMM(3), PREDEC(7)); a.jsr(ABS(FORM_DIAL)); a.lea(DISP(18, 7), SP)
#   work area (a2) 320x200, centred, x on a 16 pixel boundary; border rect at 8(a2)
a.lea(DISP(-16, 7), SP); a.movea('l', SP, A(2))
a.move('w', ABS('SCRW'), D(0)); a.subi('w', 320, D(0)); a.lsr('w', 1, D(0)); a.andi('w', 0xfff0, D(0))
a.move('w', D(0), IND(2)); a.move('w', D(0), DISP(16, 3))
a.move('w', ABS('SCRH'), D(0)); a.subi('w', 200, D(0)); a.lsr('w', 1, D(0)); a.addq('w', 8, D(0))
a.move('w', D(0), DISP(2, 2)); a.move('w', D(0), DISP(18, 3))
a.move('w', IMM(320), DISP(4, 2)); a.move('w', IMM(200), DISP(6, 2))
a.pea(DISP(8, 2)); a.move('l', A(2), PREDEC(7)); a.move('w', IMM(WIN_NAME), PREDEC(7)); a.clr('w', PREDEC(7))
a.jsr(ABS(WCALC)); a.lea(DISP(12, 7), SP)                       # WC_BORDER
a.move('l', DISP(12, 2), PREDEC(7)); a.move('l', DISP(8, 2), PREDEC(7)); a.move('w', IMM(WIN_NAME), PREDEC(7))
a.jsr(ABS(WIND_CREATE)); a.lea(DISP(10, 7), SP)
a.move('w', D(0), ABS('TITLEWIN')); a.bcc('le', 'to_nowin')
a.clr('l', PREDEC(7)); a.move('l', IMM('TITLENAME'), PREDEC(7)); a.move('w', IMM(2), PREDEC(7))  # WF_NAME
a.move('w', D(0), PREDEC(7)); a.jsr(ABS(WIND_SET)); a.lea(DISP(12, 7), SP)
a.move('l', DISP(12, 2), PREDEC(7)); a.move('l', DISP(8, 2), PREDEC(7)); a.move('w', ABS('TITLEWIN'), PREDEC(7))
a.jsr(ABS(WIND_OPEN)); a.lea(DISP(10, 7), SP)
a.lea(DISP(16, 7), SP)
a.label('to_out')
a.movem_pop([0, 1, 2], [0, 1, 2, 3])
a.rts()
a.label('to_nowin')        # no window to be had: full screen, black = pixel 15 (window palette)
a.clr('w', ABS('TITLEWIN')); a.lea(DISP(16, 7), SP)
mouse(False)
a.moveq(0, D(0)); a.move('w', ABS('SCRH'), D(1)); a.moveq(-1, D(2)); a.bsr('FILLROWS')
mouse(True)
a.bra('to_centre', short=True)
a.label('to_full')
a.bsr('CLEARSCREEN')
a.label('to_centre')
a.move('w', ABS('SCRW'), D(0)); a.subi('w', 320, D(0)); a.lsr('w', 1, D(0)); a.move('w', D(0), DISP(16, 3))
a.move('w', ABS('SCRH'), D(0)); a.subi('w', 200, D(0)); a.lsr('w', 1, D(0)); a.move('w', D(0), DISP(18, 3))
a.bra('to_out')

# ---- TITLECLOSE: after form_do, in place of the cosmetic FMD_SHRINK
GAME_PAL = 0x35c86         # the palette the title / scenario screens switch to when done (data)
a.label('TITLECLOSE')
a.movem_push([0, 1, 2], [0, 1, 2])
a.move('w', ABS('TITLEWIN'), D(0)); a.bcc('le', 'tc_nowin', short=True)
a.move('w', D(0), PREDEC(7)); a.jsr(ABS(WIND_CLOSE)); a.addq('l', 2, SP)
a.move('w', ABS('TITLEWIN'), PREDEC(7)); a.jsr(ABS(WIND_DELETE)); a.addq('l', 2, SP)
a.clr('w', ABS('TITLEWIN'))
a.label('tc_nowin')
a.move('l', ABS('TITLEMFDB'), D(0)); a.bcc('eq', 'tc_out', short=True)
a.movea('l', D(0), A(0)); a.bsr('SWAP015')                # restore the picture
a.clr('l', ABS('TITLEMFDB'))
a.label('tc_out')
#   true colour has no palette to change afterwards: the game's palette must be set before
#   the menu bar and desktop are redrawn (the game sets it after, which is fine with a palette)
a.cmpi('w', 16, ABS('PLANES')); a.bcc('ne', 'tc_ret', short=True)
a.lea(ABS(GAME_PAL), A(0)); a.bsr('SETPALETTE')
a.label('tc_ret')
a.movem_pop([0, 1, 2], [0, 1, 2])
a.rts()
a.label('TITLENAME')
a.asciz(' SimCity ')

# ---- WIDECHK: BLIT_TO_SCREEN, 16-pixel aligned case (entered at $1e90 with d0=w, d1=h).
# The original sends w > 256 to the "w = 8 mod 16" path, which copies 8 pixels too many
# (harmless on a 320 pixel wide screen, visible on wider ones).
a.label('WIDECHK')
a.cmpi('w', 0x100, D(0)); a.bcc('gt', 'wide', short=True)
a.jmp(ABS(0x1e96))
a.label('wide')
a.lsr('w', 4, D(0)); a.subq('w', 1, D(0)); a.subq('w', 1, D(1))
a.label('wd_row')
a.movea('l', A(3), A(0)); a.movea('l', A(5), A(1)); a.move('w', D(0), D(2))
a.label('wd_col')
a.move('l', POSTINC(0), POSTINC(1)); a.move('l', POSTINC(0), POSTINC(1)); a.dbra(D(2), 'wd_col')
a.adda('l', A(4), A(3)); a.adda('l', A(6), A(5)); a.dbra(D(1), 'wd_row')
a.jmp(ABS(0x1ef2))

# ---- CALCVIEW: map view size in tiles from the window's work area (replaces that part of
# update_view at $bc3c; a3 = work area GRECT, a4 = view GRECT in tiles).  Clamped to what
# the buffer and the map allow, and the window's objects are resized to match.
a.label('CALCVIEW')
a.move('w', DISP(4, 3), D(0)); a.sub('w', ABS(OB(1, 'w')), D(0)); a.lsr('w', 3, D(0))
a.cmpi('w', MAX_VIEW_W, D(0)); a.bcc('ls', 'cv_wok', short=True)
a.moveq(MAX_VIEW_W, D(0))
a.label('cv_wok')
a.move('w', D(0), DISP(4, 4))
a.lsl('w', 3, D(0))
a.move('w', D(0), ABS(OB(19, 'w')))                      # map view
a.subq('w', 8, D(0)); a.move('w', D(0), ABS(OB(20, 'w')))  # message bar (starts 8 px further right)
a.move('w', DISP(6, 3), D(0)); a.sub('w', ABS(OB(20, 'h')), D(0)); a.lsr('w', 3, D(0))
a.cmp('w', ABS('MAXTROWS'), D(0)); a.bcc('ls', 'cv_hok', short=True)
a.move('w', ABS('MAXTROWS'), D(0))
a.label('cv_hok')
a.move('w', D(0), DISP(6, 4))
a.lsl('w', 3, D(0))
a.move('w', D(0), ABS(OB(19, 'h')))
a.move('w', DISP(6, 3), ABS(OB(1, 'h')))                 # tool palette column: full height
a.rts()

# ---- WCREATE: wind_create(d0 = kind) with the whole desktop as the window's full size, so
# the main window's fuller maximises it (the other windows have no fuller).  Called from
# create_window ($aae): a6 = its frame (8(a6) = window index), a5 = the window's rect.
# The fuller only toggles back if the current rect equals the full one, and every rect the
# game sets goes through set_rect ($96e), which snaps it to the tile grid - so the full
# rect must be snapped the same way.  set_rect also stores the rect in the window's record
# and object tree, so it is run again on the real rect afterwards (idempotent).
SET_RECT = 0x96e
a.label('WCREATE')
a.movem_push([3], [3])
a.move('w', D(0), D(3))
a.lea(DISP(-8, 7), SP); a.movea('l', SP, A(3))
a.move('l', ABS(M(DESK)), IND(3)); a.move('l', ABS(M(DESK + 4)), DISP(4, 3))
a.move('l', A(3), PREDEC(7)); a.move('w', DISP(8, 6), PREDEC(7)); a.jsr(ABS(SET_RECT)); a.addq('l', 6, SP)
a.move('l', DISP(4, 3), PREDEC(7)); a.move('l', IND(3), PREDEC(7)); a.move('w', D(3), PREDEC(7))
a.jsr(ABS(WIND_CREATE)); a.lea(DISP(10, 7), SP)
a.move('w', D(0), D(3))
a.move('l', A(5), PREDEC(7)); a.move('w', DISP(8, 6), PREDEC(7)); a.jsr(ABS(SET_RECT)); a.addq('l', 6, SP)
a.move('w', D(3), D(0))
a.lea(DISP(8, 7), SP)
a.movem_pop([3], [3])
a.rts()

# ---- TITLEDO: form_do() for the title / scenario screens (same arguments: tree, start).
# In a window it runs its own event loop instead, because form_do holds the screen lock, so
# the window couldn't be moved: it handles WM_MOVED / WM_REDRAW / WM_TOPPED for the window,
# and a click on a SELECTABLE|EXIT object gets form_do's press feedback (graf_watchbox) and
# ends the dialog, returning the object.  Keys are ignored, as form_do does here.
EVNT_MULTI, OBJC_FIND, OBJC_DRAW, WIND_GET, WIND_UPDATE = 0x131a0, 0x134a0, 0x13498, 0x135b2, 0x1359a
FORM_DO, AES_CALL, RECT_ISECT = 0x131de, 0x135ee, 0x19e6
#   frame: msg -16..-1 (rect at -8), rect -24, event outputs -36..-26, watchbox intin -44,
#   watchbox addrin -48
a.label('TITLEDO')
a.tst('w', ABS('TITLEWIN')); a.bcc('ne', 'td_own', short=True)
a.jmp(ABS(FORM_DO))
a.label('td_own')
a.dc_w(0x4e56, (-64) & 0xffff)                             # link a6,#-64
a.movem_push([3, 4], [3])
a.movea('l', DISP(8, 6), A(3))                             # tree
a.label('td_loop')
for off in (-36, -34, -32, -30, -28, -26):                 # &clicks &key &kstate &button &my &mx
    a.pea(DISP(off, 6))
a.clr('l', PREDEC(7)); a.pea(DISP(-16, 6))                 # timer, message buffer
for _ in range(5):
    a.clr('l', PREDEC(7))                                  # m1 / m2 unused
a.move('l', IMM(0x00010001), PREDEC(7))                    # bmask 1, bstate 1
a.move('l', IMM(0x00130001), PREDEC(7))                    # MU_KEYBD|MU_BUTTON|MU_MESAG, 1 click
a.jsr(ABS(EVNT_MULTI)); a.lea(DISP(60, 7), SP)
a.move('w', D(0), D(3))
a.andi('w', 0x10, D(0)); a.bcc('eq', 'td_nomsg', short=True)
a.bsr('td_message')
a.label('td_nomsg')
a.move('w', D(3), D(0)); a.andi('w', 2, D(0)); a.bcc('eq', 'td_loop')
#   a click: which object?
a.move('w', DISP(-28, 6), PREDEC(7)); a.move('w', DISP(-26, 6), PREDEC(7))
a.move('w', IMM(8), PREDEC(7)); a.clr('w', PREDEC(7)); a.move('l', A(3), PREDEC(7))
a.jsr(ABS(OBJC_FIND)); a.lea(DISP(12, 7), SP)
a.move('w', D(0), D(4)); a.bcc('le', 'td_loop')
a.mulu(IMM(24), D(0)); a.movea('l', A(3), A(0)); a.adda('l', D(0), A(0))
a.move('w', DISP(8, 0), D(0)); a.andi('w', 5, D(0)); a.cmpi('w', 5, D(0)); a.bcc('ne', 'td_loop')
#   graf_watchbox(tree, obj, SELECTED, NORMAL) through the generic AES entry
a.clr('w', DISP(-44, 6)); a.move('w', D(4), DISP(-42, 6)); a.move('w', IMM(1), DISP(-40, 6))
a.clr('w', DISP(-38, 6)); a.move('l', A(3), DISP(-48, 6))
a.lea(DISP(-44, 6), A(1)); a.lea(DISP(-48, 6), A(0)); a.move('l', IMM(0x4b040101), D(0))
a.jsr(ABS(AES_CALL))
a.tst('w', D(0)); a.bcc('eq', 'td_loop')
a.move('w', D(4), D(0))
a.movem_pop([3, 4], [3])
a.dc_w(0x4e5e)                                             # unlk a6
a.rts()
#   messages for the title window (frame of TITLEDO)
a.label('td_message')
a.move('w', DISP(-10, 6), D(0)); a.cmp('w', ABS('TITLEWIN'), D(0)); a.bcc('ne', 'tm_out')
a.move('w', DISP(-16, 6), D(0))
a.cmpi('w', 20, D(0)); a.bcc('eq', 'tm_redraw')
a.cmpi('w', 28, D(0)); a.bcc('eq', 'tm_moved')
a.cmpi('w', 21, D(0)); a.bcc('ne', 'tm_out')
a.clr('l', PREDEC(7)); a.clr('l', PREDEC(7)); a.move('w', IMM(10), PREDEC(7))   # WM_TOPPED: WF_TOP
a.move('w', ABS('TITLEWIN'), PREDEC(7)); a.jsr(ABS(WIND_SET)); a.lea(DISP(12, 7), SP)
a.label('tm_out')
a.rts()
a.label('tm_moved')                  # work area x on a 16 pixel boundary (the blitter needs it)
a.pea(DISP(-24, 6)); a.pea(DISP(-8, 6)); a.move('w', IMM(WIN_NAME), PREDEC(7)); a.move('w', IMM(1), PREDEC(7))
a.jsr(ABS(WCALC)); a.lea(DISP(12, 7), SP)                  # WC_WORK
a.move('w', DISP(-24, 6), D(0)); a.addq('w', 8, D(0)); a.andi('w', 0xfff0, D(0))
a.move('w', D(0), DISP(-24, 6))
a.move('w', DISP(-24, 6), DISP(16, 3)); a.move('w', DISP(-22, 6), DISP(18, 3))   # tree root
a.pea(DISP(-8, 6)); a.pea(DISP(-24, 6)); a.move('w', IMM(WIN_NAME), PREDEC(7)); a.clr('w', PREDEC(7))
a.jsr(ABS(WCALC)); a.lea(DISP(12, 7), SP)                  # WC_BORDER
a.move('l', DISP(-4, 6), PREDEC(7)); a.move('l', DISP(-8, 6), PREDEC(7)); a.move('w', IMM(5), PREDEC(7))
a.move('w', ABS('TITLEWIN'), PREDEC(7)); a.jsr(ABS(WIND_SET)); a.lea(DISP(12, 7), SP)   # WF_CURRXYWH
a.rts()
a.label('tm_redraw')
a.move('w', IMM(1), PREDEC(7)); a.jsr(ABS(WIND_UPDATE)); a.addq('l', 2, SP)
mouse(False)
def wget(field):
    for off in (-18, -20, -22, -24):
        a.pea(DISP(off, 6))
    a.move('w', IMM(field), PREDEC(7)); a.move('w', ABS('TITLEWIN'), PREDEC(7))
    a.jsr(ABS(WIND_GET)); a.lea(DISP(20, 7), SP)
wget(11)                                                   # WF_FIRSTXYWH
a.label('tr_loop')
a.tst('w', DISP(-20, 6)); a.bcc('eq', 'tr_done'); a.tst('w', DISP(-18, 6)); a.bcc('eq', 'tr_done')
a.pea(DISP(-24, 6)); a.pea(DISP(-8, 6)); a.jsr(ABS(RECT_ISECT)); a.addq('l', 8, SP)
a.tst('w', D(0)); a.bcc('eq', 'tr_next', short=True)
a.move('l', DISP(-20, 6), PREDEC(7)); a.move('l', DISP(-24, 6), PREDEC(7))
a.move('w', IMM(8), PREDEC(7)); a.clr('w', PREDEC(7)); a.move('l', A(3), PREDEC(7))
a.jsr(ABS(OBJC_DRAW)); a.lea(DISP(16, 7), SP)
a.label('tr_next')
wget(12)                                                   # WF_NEXTXYWH
a.bra('tr_loop')
a.label('tr_done')
mouse(True)
a.clr('w', PREDEC(7)); a.jsr(ABS(WIND_UPDATE)); a.addq('l', 2, SP)
a.rts()

# ---- SNAPY: set_rect ($96e) snaps the main window's work area so the map starts on an 8
# pixel boundary.  It rounded y down, which can put the work area above where the AES lets
# the window be (it then clamps it, and the top rows of the contents end up under the title
# bar).  Round y up instead and shrink the height to match (a4 = work area GRECT).
a.label('SNAPY')
a.move('w', DISP(2, 4), D(0)); a.addi('w', 10 + 7, D(0)); a.andi('w', 0xfff8, D(0)); a.subi('w', 10, D(0))
a.move('w', D(0), D(1)); a.sub('w', DISP(2, 4), D(1))       # moved down by d1
a.move('w', D(0), DISP(2, 4))
a.move('w', DISP(6, 4), D(0)); a.sub('w', D(1), D(0))
a.subi('w', 10, D(0)); a.andi('w', 0xfff8, D(0)); a.addi('w', 10, D(0))
a.move('w', D(0), DISP(6, 4))
a.rts()

# ---- OPENMAIN: open_window($c2e) for the main window, then maximise it the way its fuller
# does (so the fuller restores the original size), unless it was open already or is full
# size anyway (ST low).  Same arguments as open_window: (index.w, GRECT *grow_from).
OPEN_WINDOW, WGET, RECTEQ, FULLED = 0xc2e, 0x8c8, 0x1a44, 0xbb2e
WINTAB = 0x43064            # the game's window records, 32 bytes each; +4 = "open" flag (BSS)
a.label('OPENMAIN')
a.dc_w(0x4e56, (-16) & 0xffff)                             # link a6,#-16
a.movem_push([3], [])
a.move('w', ABS(M(WINTAB + 4)), D(3))
a.move('l', DISP(10, 6), PREDEC(7)); a.move('w', DISP(8, 6), PREDEC(7))
a.jsr(ABS(OPEN_WINDOW)); a.addq('l', 6, SP)
a.tst('w', D(3)); a.bcc('ne', 'om_done', short=True)
a.pea(DISP(-16, 6)); a.move('w', IMM(5), PREDEC(7)); a.clr('w', PREDEC(7))   # WF_CURRXYWH
a.jsr(ABS(WGET)); a.addq('l', 8, SP)
a.pea(DISP(-8, 6)); a.move('w', IMM(7), PREDEC(7)); a.clr('w', PREDEC(7))    # WF_FULLXYWH
a.jsr(ABS(WGET)); a.addq('l', 8, SP)
a.pea(DISP(-8, 6)); a.pea(DISP(-16, 6)); a.jsr(ABS(RECTEQ)); a.addq('l', 8, SP)
a.tst('w', D(0)); a.bcc('ne', 'om_done', short=True)
a.clr('w', PREDEC(7)); a.jsr(ABS(FULLED)); a.addq('l', 2, SP)
a.label('om_done')
a.movem_pop([3], [])
a.dc_w(0x4e5e)                                             # unlk a6
a.rts()

# ---- MENUFIX (d0 = menu tree, just fetched with rsrc_gaddr; stores it in place of the
# original "move.l d0,menutree").  On screens at least 400 pixels wide: the desk menu title
# shows " SimCity " instead of the Atari logo (the other titles and their dropdowns move
# right to make room), and the Windows dropdown sits under its title like the others - the
# RSC shifts it left so it fits on a 320 pixel screen.  (Object numbers from SIMCITY.RSC.)
MENUTREE = 0x4300c          # (BSS)
DESK_TITLE, TITLES_BOX, MENU_TITLES = 3, 2, (4, 5, 6, 7)
DROPDOWNS, WIN_TITLE, WIN_DROPDOWN = (18, 27, 34), 7, 43
def MO(n, field):
    return {'spec': 12, 'x': 16, 'w': 20}[field] + 24 * n
a.label('MENUFIX')
a.move('l', D(0), ABS(M(MENUTREE)))
a.cmpi('w', 400, ABS('SCRW')); a.bcc('lo', 'mf_out')
a.movem_push([0, 1, 2], [0])
a.movea('l', D(0), A(0))
a.moveq(0, D(1)); a.move('w', DISP(MO(DESK_TITLE, 'w'), 0), D(1)); a.divu(IMM(3), D(1))   # char width
a.mulu(IMM(6), D(1))                                       # " SimCity " is 6 chars wider
a.move('l', IMM('TITLENAME'), DISP(MO(DESK_TITLE, 'spec'), 0))
a.add_to('w', D(1), DISP(MO(DESK_TITLE, 'w'), 0))
a.add_to('w', D(1), DISP(MO(TITLES_BOX, 'w'), 0))
for n in MENU_TITLES + DROPDOWNS:
    a.add_to('w', D(1), DISP(MO(n, 'x'), 0))
a.move('w', DISP(MO(TITLES_BOX, 'x'), 0), D(0)); a.add('w', DISP(MO(WIN_TITLE, 'x'), 0), D(0))
a.move('w', D(0), D(2)); a.add('w', DISP(MO(WIN_DROPDOWN, 'w'), 0), D(2))
a.cmp('w', ABS('SCRW'), D(2)); a.bcc('ls', 'mf_fits', short=True)
a.move('w', ABS('SCRW'), D(0)); a.sub('w', DISP(MO(WIN_DROPDOWN, 'w'), 0), D(0))
a.label('mf_fits')
a.move('w', D(0), DISP(MO(WIN_DROPDOWN, 'x'), 0))
a.movem_pop([0, 1, 2], [0])
a.label('mf_out')
a.rts()

# =============================================================================================
# Screens with more than 16 colours: 8 interleaved bitplanes (TT low, Falcon 256 colours) and
# 16 bit true colour (Falcon).  The game draws everything in 16 colour (4 plane) form into
# off-screen buffers; NEWBLIT converts while copying to the screen.  Its colours are set with
# Setpalette (ST palette registers); SETPAL also sets them through the VDI (vs_color), using
# the same VDI-index -> pixel mapping as 16 colours, so GEM's own colours follow the game's
# palette as they do in 16 colours, and in true colour builds the pixel conversion tables.
# =============================================================================================
VDIHANDLE = 0x430e4         # the game's VDI workstation handle (BSS)
SAVEDPAL = 0x42eea          # the palette the game saved at start-up and restores at exit (BSS)
MAP16 = [0, 15, 1, 2, 4, 6, 3, 5, 7, 8, 9, 10, 12, 14, 11, 13]   # VDI index -> pixel, 16 colours

# ---- VDI calls through our own parameter block
a.label('VDICALL')          # contrl filled in; d0-d2/a0-a2 preserved
a.movem_push([0, 1, 2], [0, 1, 2])
a.lea(ABS('VPB'), A(0))
for lbl in ('VCONTRL', 'VINTIN', 'VPTSIN', 'VINTOUT', 'VPTSOUT'):
    a.move('l', IMM(lbl), POSTINC(0))
a.move('l', IMM('VPB'), D(1)); a.moveq(0x73, D(0)); a.dc_w(0x4e42)   # trap #2
a.movem_pop([0, 1, 2], [0, 1, 2])
a.rts()
def vdi_contrl(opcode, nintin):
    a.lea(ABS('VCONTRL'), A(0)); a.move('w', IMM(opcode), IND(0)); a.clr('w', DISP(2, 0))
    a.move('w', IMM(nintin), DISP(6, 0)); a.move('w', ABS(M(VDIHANDLE)), DISP(12, 0))
a.label('VSRAW')            # vs_color(d1 = index, VINTIN+2.. = r,g,b 0..1000)
a.move('l', A(0), PREDEC(7))
a.move('w', D(1), ABS('VINTIN')); vdi_contrl(14, 4); a.bsr('VDICALL')
a.movea('l', POSTINC(7), A(0))
a.rts()
a.label('VQ')               # vq_color(d1 = index, set) -> VINTOUT+2.. = r,g,b
a.move('l', A(0), PREDEC(7))
a.lea(ABS('VINTIN'), A(0)); a.move('w', D(1), IND(0)); a.move('w', IMM(1), DISP(2, 0))
vdi_contrl(26, 2); a.bsr('VDICALL')
a.movea('l', POSTINC(7), A(0))
a.rts()

# ---- VDISAVE / VDIRESTORE: VDI colours 0..15 (and 255 in 8 planes) at start-up / at exit
def vdi_save_loop(prefix, restore):
    a.movem_push([0, 1, 2, 3], [0, 1])
    a.moveq(0, D(3))
    a.label(prefix + 'loop')
    a.move('w', D(3), D(1)); a.cmpi('w', 16, D(1)); a.bcc('ne', prefix + 'idx', short=True)
    a.cmpi('w', 8, ABS('PLANES')); a.bcc('ne', prefix + 'done', short=True)
    a.move('w', IMM(255), D(1))
    a.label(prefix + 'idx')
    a.move('w', D(3), D(0)); a.mulu(IMM(6), D(0)); a.lea(ABS('VSAVE'), A(0)); a.adda('l', D(0), A(0))
    a.lea(ABS('VINTIN'), A(1)) if restore else a.lea(ABS('VINTOUT'), A(1))
    a.addq('l', 2, A(1))
    if restore:
        for _ in range(3):
            a.move('w', POSTINC(0), POSTINC(1))
        a.bsr('VSRAW')
    else:
        a.bsr('VQ')
        for _ in range(3):
            a.move('w', POSTINC(1), POSTINC(0))
    a.addq('w', 1, D(3)); a.cmpi('w', 17, D(3)); a.bcc('lt', prefix + 'loop', short=True)
    a.label(prefix + 'done')
    a.movem_pop([0, 1, 2, 3], [0, 1])
    a.rts()
a.label('VDISAVE'); vdi_save_loop('vds_', False)
a.label('VDIRESTORE'); vdi_save_loop('vdr_', True)

# ---- VSST: vs_color(d1 = VDI index, d0 = ST palette word)
a.label('VSST')
a.movem_push([0, 1, 2], [0, 1])
a.lea(ABS('VINTIN'), A(0)); a.addq('l', 2, A(0)); a.lea(ABS('CH1000'), A(1))
for shift in (8, 4, 0):
    a.move('w', D(0), D(2))
    if shift:
        a.lsr('w', shift, D(2))
    a.andi('w', 15, D(2)); a.add('w', D(2), D(2)); a.move('w', IDX(0, 1, D(2)), POSTINC(0))
a.bsr('VSRAW')
a.movem_pop([0, 1, 2], [0, 1])
a.rts()

# ---- RGB565: d0 = ST palette word -> Falcon true colour word (RRRRRGGGGGGBBBBB)
a.label('RGB565')
a.movem_push([1, 2], [0])
a.lea(ABS('CH5'), A(0)); a.moveq(0, D(2)); a.moveq(0, D(1))
a.move('w', D(0), D(1)); a.lsr('w', 8, D(1)); a.andi('w', 15, D(1)); a.move('b', IDX(0, 0, D(1)), D(2))
a.lsl('w', 6, D(2))
a.move('w', D(0), D(1)); a.lsr('w', 4, D(1)); a.andi('w', 15, D(1)); a.or_('b', IDX(16, 0, D(1)), D(2))
a.lsl('w', 5, D(2))
a.move('w', D(0), D(1)); a.andi('w', 15, D(1)); a.or_('b', IDX(0, 0, D(1)), D(2))
a.move('w', D(2), D(0))
a.movem_pop([1, 2], [0])
a.rts()

# ---- SETPAL (a0 = ST palette, 16 words): VDI colours, and true colour tables
a.label('SETPAL')
a.movem_push([0, 1, 2, 3], [0, 1, 2, 3])
a.tst('w', ABS(M(VDIHANDLE))); a.bcc('eq', 'sp_out')
a.movea('l', A(0), A(3))
a.cmpa('l', IMM(M(SAVEDPAL), reloc=True), A(3)); a.bcc('ne', 'sp_set', short=True)
a.bsr('VDIRESTORE'); a.bra('sp_out')                    # the game's exit restore
a.label('sp_set')
a.moveq(0, D(3))
a.label('sp_loop')
a.lea(ABS('MAP16'), A(0)); a.moveq(0, D(0)); a.move('b', IDX(0, 0, D(3)), D(0))
a.add('w', D(0), D(0)); a.move('w', IDX(0, 3, D(0)), D(0))
a.move('w', D(3), D(1)); a.bsr('VSST')
a.addq('w', 1, D(3)); a.cmpi('w', 16, D(3)); a.bcc('lt', 'sp_loop', short=True)
a.cmpi('w', 8, ABS('PLANES')); a.bcc('ne', 'sp_tc', short=True)
a.move('w', DISP(30, 3), D(0)); a.move('w', IMM(255), D(1)); a.bsr('VSST')   # pixel 15
a.label('sp_tc')
a.cmpi('w', 16, ABS('PLANES')); a.bcc('ne', 'sp_out')
a.lea(ABS('TCTAB'), A(1)); a.movea('l', A(3), A(0)); a.moveq(15, D(3))
a.label('sp_tct')
a.move('w', POSTINC(0), D(0)); a.bsr('RGB565'); a.move('w', D(0), POSTINC(1)); a.dbra(D(3), 'sp_tct')
a.lea(ABS('TCTAB'), A(0)); a.lea(ABS('PAIRTAB'), A(1)); a.moveq(0, D(3))
a.label('sp_pair')
a.move('w', D(3), D(0)); a.lsr('w', 4, D(0)); a.add('w', D(0), D(0)); a.move('w', IDX(0, 0, D(0)), D(1))
a.swap(D(1))
a.move('w', D(3), D(0)); a.andi('w', 15, D(0)); a.add('w', D(0), D(0)); a.move('w', IDX(0, 0, D(0)), D(1))
a.move('l', D(1), POSTINC(1))
a.addq('w', 1, D(3)); a.cmpi('w', 256, D(3)); a.bcc('lt', 'sp_pair', short=True)
a.label('sp_out')
a.movem_pop([0, 1, 2, 3], [0, 1, 2, 3])
a.rts()

# ---- SETPALETTE (a0): Setpalette (XBIOS 6) + SETPAL
a.label('SETPALETTE')
a.movem_push([0, 1, 2], [0, 1, 2])
a.move('l', A(0), PREDEC(7)); a.move('w', IMM(6), PREDEC(7)); a.dc_w(0x4e4e); a.addq('l', 6, SP)
a.movem_pop([0, 1, 2], [0, 1, 2])
a.bra('SETPAL')

# ---- XBIOSHOOK: the game's XBIOS binding ($ce); Setpalette also goes through SETPAL
XBIOS_RET = 0x3d92a         # where the binding keeps its caller's return address (BSS)
a.label('XBIOSHOOK')
a.move('l', POSTINC(7), ABS(M(XBIOS_RET)))
a.cmpi('w', 6, IND(7)); a.bcc('eq', 'xh_pal', short=True)
a.dc_w(0x4e4e)
a.jmp(ABS(0xf0))
a.label('xh_pal')
a.movea('l', DISP(2, 7), A(0)); a.bsr('SETPALETTE')
a.jmp(ABS(0xf0))

# ---- NEWBLIT: BLIT_TO_SCREEN ($1cc2) for 8 plane and true colour screens (args: MFDB *src,
# GRECT *srcrect, point *dst).  Like the original it works in 8 pixel columns and assumes
# src x and dst x agree mod 8; partial columns at the edges are masked.
a.label('NEWBLIT')
a.cmpi('w', 4, ABS('PLANES')); a.bcc('ne', 'nb_go', short=True)
a.movea('l', DISP(4, 7), A(0)); a.movea('l', DISP(8, 7), A(1)); a.jmp(ABS(0x1cca))
a.label('nb_go')
a.movem_push([2, 3, 4, 5, 6, 7], [2, 3, 4, 5, 6])
a.movea('l', DISP(48, 7), A(0)); a.movea('l', DISP(52, 7), A(1)); a.movea('l', DISP(56, 7), A(2))
a.tst('w', DISP(4, 1)); a.bcc('eq', 'nb_done'); a.tst('w', DISP(6, 1)); a.bcc('eq', 'nb_done')
#   source: start address, line length (a4), byte steps between 8 pixel columns (d6: 1, 7)
a.move('w', DISP(8, 0), D(0)); a.lsl('w', 3, D(0)); a.movea('w', D(0), A(4))
a.movea('l', IND(0), A(3))
a.moveq(0, D(1)); a.move('w', DISP(2, 1), D(1)); a.mulu(D(0), D(1)); a.adda('l', D(1), A(3))
a.move('w', IND(1), D(2))
a.move('w', D(2), D(1)); a.lsr('w', 4, D(1)); a.lsl('w', 3, D(1)); a.adda('w', D(1), A(3))
a.move('l', IMM(0x00070001), D(6)); a.btst_imm(3, D(2)); a.bcc('eq', 'nb_s1', short=True)
a.addq('l', 1, A(3)); a.swap(D(6))
a.label('nb_s1')
#   number of columns - 1, and the masks of the first and last column
a.move('w', DISP(4, 1), D(3)); a.add('w', D(2), D(3)); a.subq('w', 1, D(3))
a.move('w', D(3), D(4)); a.lsr('w', 3, D(4)); a.move('w', D(2), D(1)); a.lsr('w', 3, D(1)); a.sub('w', D(1), D(4))
a.move('w', D(4), ABS('BL_N'))
a.move('w', D(2), D(1)); a.andi('w', 7, D(1)); a.move('w', IMM(0xff), D(0)); a.lsr('w', D(1), D(0))
a.andi('w', 7, D(3)); a.addq('w', 1, D(3)); a.move('w', IMM(0xff00), D(1)); a.lsr('w', D(3), D(1))
a.andi('w', 0xff, D(1))
a.tst('w', D(4)); a.bcc('ne', 'nb_m2', short=True); a.and_('w', D(1), D(0))
a.label('nb_m2')
def repl():                # d0.b -> d0.l with the byte in all four bytes (uses d7)
    a.andi('l', 0xff, D(0)); a.mulu(IMM(0x0101), D(0)); a.move('l', D(0), D(7)); a.swap(D(7)); a.or_('l', D(7), D(0))
repl(); a.move('l', D(0), ABS('BL_FMASK'))
a.move('w', D(1), D(0)); repl(); a.move('l', D(0), ABS('BL_LMASK'))
a.move('w', DISP(6, 1), ABS('BL_ROWS'))
#   destination
a.moveq(0, D(1)); a.move('w', DISP(2, 2), D(1)); a.mulu(ABS('BPL'), D(1)); a.add('l', ABS(M(PHYS)), D(1))
a.move('w', IND(2), D(2))
a.cmpi('w', 16, ABS('PLANES')); a.bcc('eq', 'nb_dtc')
a.moveq(0, D(0)); a.move('w', D(2), D(0)); a.lsr('w', 4, D(0)); a.lsl('w', 4, D(0)); a.add('l', D(0), D(1))
a.move('l', IMM(0x000f0001), D(0)); a.btst_imm(3, D(2)); a.bcc('eq', 'nb_d1', short=True)
a.addq('l', 1, D(1)); a.swap(D(0))
a.label('nb_d1')
a.move('l', D(0), ABS('BL_DSTEP')); a.move('l', D(1), ABS('BL_DST'))
#   8 planes: planes 0-3 from the source, 4-7 cleared
a.moveq(0, D(7))
a.label('r8_row')
a.movea('l', A(3), A(5)); a.movea('l', ABS('BL_DST'), A(6)); a.move('l', D(6), D(5)); a.move('l', ABS('BL_DSTEP'), D(4))
a.move('l', ABS('BL_FMASK'), D(1)); a.bsr('r8_masked')
a.move('w', ABS('BL_N'), D(2)); a.bcc('eq', 'r8_next', short=True)
a.subq('w', 1, D(2)); a.bra('r8_entry', short=True)
a.label('r8_full')
a.movep_load(0, 5, D(0)); a.movep_store(D(0), 0, 6); a.movep_store(D(7), 8, 6)
a.adda('w', D(5), A(5)); a.swap(D(5)); a.adda('w', D(4), A(6)); a.swap(D(4))
a.label('r8_entry')
a.dbra(D(2), 'r8_full')
a.move('l', ABS('BL_LMASK'), D(1)); a.bsr('r8_masked')
a.label('r8_next')
a.adda('l', A(4), A(3)); a.moveq(0, D(0)); a.move('w', ABS('BPL'), D(0)); a.add_to('l', D(0), ABS('BL_DST'))
a.subq('w', 1, ABS('BL_ROWS')); a.bcc('ne', 'r8_row')
a.bra('nb_done')
a.label('r8_masked')
a.movep_load(0, 5, D(0)); a.and_('l', D(1), D(0)); a.not_('l', D(1))
a.movep_load(0, 6, D(3)); a.and_('l', D(1), D(3)); a.or_('l', D(0), D(3)); a.movep_store(D(3), 0, 6)
a.movep_load(8, 6, D(3)); a.and_('l', D(1), D(3)); a.movep_store(D(3), 8, 6)
a.adda('w', D(5), A(5)); a.swap(D(5)); a.adda('w', D(4), A(6)); a.swap(D(4))
a.rts()
#   true colour: 8 pixels -> 4 lookups of pixel pairs
a.label('nb_dtc')
a.moveq(0, D(0)); a.move('w', D(2), D(0)); a.andi('w', 0xfff8, D(0)); a.add('l', D(0), D(0)); a.add('l', D(0), D(1))
a.move('l', D(1), ABS('BL_DST'))
a.lea(ABS('SPREAD'), A(0)); a.lea(ABS('PAIRTAB'), A(1)); a.lea(ABS('TCTAB'), A(2))
a.label('rt_row')
a.movea('l', A(3), A(5)); a.movea('l', ABS('BL_DST'), A(6)); a.move('l', D(6), D(5))
a.move('l', ABS('BL_FMASK'), D(1)); a.bsr('rt_masked')
a.move('w', ABS('BL_N'), D(2)); a.bcc('eq', 'rt_next', short=True)
a.subq('w', 1, D(2)); a.bra('rt_entry', short=True)
a.label('rt_full')
a.bsr('rt_spread')
for _ in range(4):
    a.rol('l', 8, D(7)); a.moveq(0, D(3)); a.move('b', D(7), D(3)); a.lsl('w', 2, D(3))
    a.move('l', IDX(0, 1, D(3)), POSTINC(6))
a.adda('w', D(5), A(5)); a.swap(D(5))
a.label('rt_entry')
a.dbra(D(2), 'rt_full')
a.move('l', ABS('BL_LMASK'), D(1)); a.bsr('rt_masked')
a.label('rt_next')
a.adda('l', A(4), A(3)); a.moveq(0, D(0)); a.move('w', ABS('BPL'), D(0)); a.add_to('l', D(0), ABS('BL_DST'))
a.subq('w', 1, ABS('BL_ROWS')); a.bcc('ne', 'rt_row')
a.label('nb_done')
a.movem_pop([2, 3, 4, 5, 6, 7], [2, 3, 4, 5, 6])
a.rts()
a.label('rt_spread')        # d7 = 8 pixel values (4 bits each, leftmost in the top nibble)
a.movep_load(0, 5, D(0))
a.moveq(0, D(3)); a.move('b', D(0), D(3)); a.lsl('w', 2, D(3)); a.move('l', IDX(0, 0, D(3)), D(7))
for _ in range(3):
    a.lsr('l', 8, D(0)); a.moveq(0, D(3)); a.move('b', D(0), D(3)); a.lsl('w', 2, D(3))
    a.add('l', D(7), D(7)); a.or_('l', IDX(0, 0, D(3)), D(7))
a.rts()
a.label('rt_masked')        # d1.b = mask, leftmost pixel in bit 7
a.bsr('rt_spread')
a.moveq(7, D(4))
a.label('rm_px')
a.rol('l', 4, D(7)); a.add('b', D(1), D(1)); a.bcc('cc', 'rm_skip', short=True)
a.move('w', D(7), D(3)); a.andi('w', 15, D(3)); a.add('w', D(3), D(3)); a.move('w', IDX(0, 2, D(3)), IND(6))
a.label('rm_skip')
a.addq('l', 2, A(6)); a.dbra(D(4), 'rm_px')
a.adda('w', D(5), A(5)); a.swap(D(5))
a.rts()

# ---- data for the above
a.align(4)
a.label('BL_FMASK'); a.dc_l(0)
a.label('BL_LMASK'); a.dc_l(0)
a.label('BL_DST'); a.dc_l(0)
a.label('BL_DSTEP'); a.dc_l(0)
a.label('BL_N'); a.dc_w(0)
a.label('BL_ROWS'); a.dc_w(0)
a.label('VPB'); a.ds(20)
a.label('VCONTRL'); a.ds(24)
a.label('VINTIN'); a.ds(16)
a.label('VPTSIN'); a.ds(16)
a.label('VINTOUT'); a.ds(16)
a.label('VPTSOUT'); a.ds(16)
a.label('VSAVE'); a.ds(17 * 6)
a.label('MAP16'); a.buf += bytes(MAP16)
def st4(n):                 # ST/STE palette nibble -> 4 bit level
    return ((n & 7) << 1) | ((n >> 3) & 1)
a.label('CH1000'); a.dc_w(*[(st4(n) * 1000 + 7) // 15 for n in range(16)])
a.label('CH5'); a.buf += bytes((st4(n) << 1) | (st4(n) >> 3) for n in range(16))
a.buf += bytes((st4(n) << 2) | (st4(n) >> 2) for n in range(16))          # CH5+16: 6 bit green
a.align(4)
a.label('TCTAB'); a.ds(32)
a.label('SPREAD')
a.dc_l(*[sum(1 << (4 * (7 - j)) for j in range(8) if b & (0x80 >> j)) for b in range(256)])
a.label('PAIRTAB'); a.ds(1024)

code = a.finish()
assert CODE - base + len(code) <= CHUNK, hex(len(code))
p.patch(CODE, code, relocs=a.relocs)
syms.update(a.labels)

# --------------------------------------------------------------------------
# 3. patches to the original code
# --------------------------------------------------------------------------
def patch_asm(off, fn, size, **checks):
    """p.patch() with what fn assembles, filled up to size with nops"""
    x = Asm(off, syms)
    fn(x)
    b = x.finish()
    assert len(b) <= size, (hex(off), len(b), size)
    p.patch(off, b + b'\x4e\x71' * ((size - len(b)) // 2), relocs=x.relocs, **checks)

# 3a. resolution check ($232a..$233e): "if work_out[0] > 320 || work_out[1] > 200: fail"
#     ->  jsr NEWINIT / tst.w d0 / beq.w ok
def f(x):
    x.jsr(ABS('NEWINIT')); x.tst('w', D(0)); x.bcc('eq', 0x2368)
patch_asm(0x232a, f, 0x233e - 0x232a, expect=bytes.fromhex('0c79014000'), allow_drop=(4, 14))

# 3b. BLIT_TO_SCREEN ($1cc2) - the only code that writes to screen memory directly.
#     screen address = Physbase + y * BPL   (was y * 160, in 16 bits)
def f(x):
    x.move('w', D(1), D(2))
    x.mulu(ABS('BPL'), D(2))
    x.movea('l', ABS(M(PHYS)), A(5))
    x.adda('l', D(2), A(5))
patch_asm(0x1ce2, f, 16, expect=bytes.fromhex('eb413401e541d2422a79'), allow_drop=(10,))
#     row stride: move.w #160,d0 / movea.l d0,a6  ->  movea.w BPL,a6
patch_asm(0x1d08, lambda x: x.movea('w', ABS('BPL'), A(6)), 6, expect=bytes.fromhex('303c00a02c40'))
#     wide aligned blits: cmp.w #$100,d0 / bgt.b $1ea6  ->  jmp WIDECHK
patch_asm(0x1e90, lambda x: x.jmp(ABS('WIDECHK')), 6, expect=bytes.fromhex('b07c01006e10'))

# 3c. resizable main window.  The original sizes the map view from the window's work area
#     but renders it into a fixed 256x152 buffer (all ST low can show), so enlarging the
#     window on a bigger screen wrote past the buffer and crashed.  The buffer is now
#     MAPBUF_W pixels wide and screen height (allocated by NEWINIT), and everything that
#     draws into it uses its pitch.
MAPBUF_OLD = 0x524d8
P = MAPBUF_PITCH
#   buffer address: movea.l #MAPBUF_OLD,An  ->  movea.l BUFPTR,An   (a0, a1, a4)
for off, opc in ((0xb8e2, 0x207c), (0x12468, 0x287c)):    # ($121cc: below)
    p.patch(off, struct.pack('>HI', opc - 3, BUFPTR), relocs=[2], expect=struct.pack('>HI', opc, M(MAPBUF_OLD)))
#   tile renderer ($b8d0): 8x8 tiles drawn with movep, one tile row = 8 buffer rows
p.patch(0xb8e8, struct.pack('>HH', 0xc2fc, 8 * P), expect=bytes.fromhex('e741ef41'))  # mulu.w #8*P,d1
for i in range(1, 8):                                      # movep.l d0,i*$80(a4)
    p.patch(0xb954 + 6 * i, struct.pack('>HH', 0x01cc, i * P), expect=struct.pack('>HH', 0x01cc, i * 0x80))
p.patch(0xb93a, struct.pack('>I', 8 * P), expect=struct.pack('>I', 0x400))   # movea.l #8*P,a3
#   sprites, unclipped ($121ba): y*128, word index, pitch $80
def f(x):
    x.mulu(IMM(P), D(1)); x.movea('l', ABS('BUFPTR'), A(1)); x.adda('l', D(1), A(1))
    x.movea('w', IMM(P), A(2))
patch_asm(0x121ca, f, 0x121dc - 0x121ca, expect=bytes.fromhex('ef41227c'), allow_drop=(4,))
#   sprites, clipped ($12454): y*128, right edge at 256 pixels, pitch $80
p.patch(0x124b6, struct.pack('>HHH', 0xc2fc, P, 0xd9c1), expect=bytes.fromhex('ef4148c1d9c1'))
p.patch(0x124cc, struct.pack('>H', MAPBUF_W), expect=bytes.fromhex('0100'))
p.patch(0x12572, struct.pack('>H', P), expect=bytes.fromhex('0080'))
#   update_view ($bc22): view size from the work area -> CALCVIEW
def f(x):
    x.jsr(ABS('CALCVIEW')); x.bra(0xbc5c, short=True)
patch_asm(0xbc3c, f, 0xbc5c - 0xbc3c, expect=bytes.fromhex('302b00049079'), allow_drop=(6, 22))
#   the tool palette column becomes a filled box, so nothing is left unpainted below it
p.patch(OB(1, 'type'), struct.pack('>H', 0x14), expect=struct.pack('>H', 0x19))   # G_IBOX -> G_BOX
p.patch(OB(1, 'spec'), struct.pack('>I', 0x00000078), expect=bytes(4))             # solid grey (VDI 8)
#   set_rect ($96e): the main window's work width is snapped to a multiple of 16 rounding
#   up when the remainder is 4 or more, which could make a maximised window wider than the
#   screen (its scroll bar and size box off the edge).  Always round down instead.
p.patch(0x9cc, b'\x60\x06', expect=b'\x67\x06')       # beq.b -> bra.b over the "+16"
#   set_rect ($96e): main window y / height snapping -> SNAPY
patch_asm(0x9d4, lambda x: x.jsr(ABS('SNAPY')), 0x9fc - 0x9d4, expect=bytes.fromhex('302c0002d07c000a'))
#   screens with more than 16 colours: BLIT_TO_SCREEN starts with a jump to NEWBLIT (which
#   continues the original for 4 planes), and the XBIOS binding goes through XBIOSHOOK
patch_asm(0x1cc2, lambda x: x.jmp(ABS('NEWBLIT')), 8, expect=bytes.fromhex('206f0004226f0008'))
patch_asm(0xce, lambda x: x.jmp(ABS('XBIOSHOOK')), 10, expect=bytes.fromhex('23df'), allow_drop=(2,))
#   title / scenario screens: form_do -> TITLEDO (movable window)
for off in (0x1a2, 0x2b8):
    patch_asm(off, lambda x: x.jsr(ABS('TITLEDO')), 6, expect=struct.pack('>HI', 0x4eb9, FORM_DO))
#   menu bar: after rsrc_gaddr fetches the menu tree, "move.l d0,menutree" -> jsr MENUFIX
patch_asm(0x2530, lambda x: x.jsr(ABS('MENUFIX')), 6, expect=struct.pack('>HI', 0x23c0, M(MENUTREE)))
#   open the main window maximised: both places that open it (new/loaded city or scenario at
#   $bb24, the Windows menu at $b48c) call OPENMAIN instead of open_window
for off in (0xbb24, 0xb48c):
    patch_asm(off, lambda x: x.jsr(ABS('OPENMAIN')), 6, expect=struct.pack('>HI', 0x4eb9, OPEN_WINDOW))
#   window creation ($aae): full size = the whole desktop (only the main window has a fuller)
def f(x):
    x.move('w', DISP(10, 6), D(0)); x.jsr(ABS('WCREATE')); x.bra(0xbac, short=True)
patch_asm(0xb98, f, 0xbac - 0xb98, expect=bytes.fromhex('2f2d00042f153f2e000a4eb9'), allow_drop=(12,))

# 3d. title / scenario screens ($12c / $232): the cosmetic FMD_GROW before the picture is
#     drawn -> TITLEOPEN (window or black screen), the FMD_SHRINK after form_do -> TITLECLOSE
FMD = '2f3c014000c842a742a72f3c00a000643f3c000{}4eb9'
for off, tree, pal in ((0x15e, TITLE_TREES[0], 'TITLEPAL'), (0x274, TITLE_TREES[1], 'SCENPAL')):
    patch_asm(off, lambda x: (x.lea(ABS(tree), A(0)), x.lea(ABS(pal), A(1)), x.jsr(ABS('TITLEOPEN'))),
              0x17c - 0x15e, expect=bytes.fromhex(FMD.format(1)), allow_drop=(0x16,))
for off in (0x1b2, 0x2c8):
    patch_asm(off, lambda x: x.jsr(ABS('TITLECLOSE')), 0x1d0 - 0x1b2,
              expect=bytes.fromhex(FMD.format(2)), allow_drop=(0x16,))

# 3e. title / scenario screens: form_dial + objc_draw rectangles 320x200 -> full screen
n = 0
for off in range(0x100, 0x350, 2):
    if p.img[off:off + 6] == bytes.fromhex('2f3c014000c8'):
        patch_asm(off, lambda x: x.move('l', ABS('SCRW'), PREDEC(7)), 6)
        n += 1
assert n == 6, n

# 3f. window redraw handler ($d0a): ignore handles that aren't one of the game's windows
#     (a stale WM_REDRAW for the closed title window would otherwise use a garbage tree)
def f(x):
    x.move('w', D(0), DISP(-2, 6)); x.bcc('mi', 0xdd6)
patch_asm(0xd1e, f, 8, expect=bytes.fromhex('3d40fffe302efffe'))

# --------------------------------------------------------------------------
# 4. resource file: update the "wrong resolution" alert (free string 0)
# --------------------------------------------------------------------------
old = b'[3][ SimCity will only run|in low resolution mode!][Sorry]'
new = b'[3][SimCity needs a mode with|16 or more colours][Sorry]'
i = rsc.find(old)
assert i > 0 and len(new) <= len(old)
alert = (i, base64.b64encode(new + bytes(len(old) - len(new))).decode())

# --------------------------------------------------------------------------
# 5. the web script: docs/simcity/simcity.js puts the patches in the game from the user's
#    disk, and makes the two window palettes
# --------------------------------------------------------------------------
patches = [(off, base64.b64encode(data).decode(), relocs) for off, data, relocs in p.edits]
with open(script, 'w') as f:
    f.write('// Copyright (C) 2026 Neil Rackett\n\n')
    f.write('Remastered.data.simcity = {\n')
    f.write(f'\tgrow: {CHUNK},\n\tpatches: [\n')
    f.writelines(f'\t\t{json.dumps(patch)},\n' for patch in patches)
    f.write(f'\t],\n\tpalettes: {json.dumps(palettes)},\n\talert: {json.dumps(alert)},\n}};\n')
print(f"{script}: {len(patches)} patches")
