; Copyright (C) 2026 Neil Rackett

; tt.s - Lemmings 2 in TT medium resolution: the code that stays in memory
;
; The game draws a level into two 320x200 screens of its own and shows
; them in ST low: 160 lines of the level and a 40 line panel of tools. On
; a TT, this draws the level into two 640x480 screens instead and shows
; those in TT medium: 440 lines of the level at one screen pixel to each
; of the game's, so four times as much of it, and the panel under the
; middle. Everything outside a level (titles, menus, the map) is left as
; it was, in ST low.
;
; The launcher (lemm2tt.s) copies this to BLOB and the hard disk loader
; calls tt_install once the game is in memory. That checks every address
; in tt_sites.s holds the bytes it expects, and if so hooks the game's
; screen mode routine: mode 0 is a level (tt_enter), the others are the
; rest of the game (tt_leave).
;
; While a level is up:
;
;   - The play area routines are replaced by copies that draw 320 bytes
;     to the line through tt_win (tt_lifted.s, made from the game's own
;     code by tools/mktt.py), and the level itself is copied in by tt_bg.
;   - The game still draws the panel, untouched, into its own screens;
;     tt_flip copies those 40 lines into ours with each new frame.
;   - The pointer is drawn on our screen by tt_mouse, which tells the
;     game where it is in the game's terms: a place in the level's
;     window, or a place in the panel.
;   - Timer B changes to the panel's palette 440 lines down, not 160. It
;     counts lines in 8 bits, so it is set to 220 and acts the second time.
;
; A level is as big as the scroll limits in its header say, and many are
; smaller than 640x440: those are shown whole in the middle of the screen
; and don't scroll. The window is the part of the screen the level is in.
;
; Screen memory: a 640x480 screen is 153,600 bytes and there are two, so
; they sit above 1MB where the loader used to keep the disk; the launcher
; puts that in TT RAM. The game itself never leaves the bottom megabyte.

BLOB		equ	$150000		; where this runs
; The two 640x480 screens. The first starts a little above the game's
; memory, as the game can draw a sprite from above the top of a screen.
SCREEN_A	equ	$102000
SCREEN_SIZE	equ	640*480/2
SCREEN_B	equ	SCREEN_A+SCREEN_SIZE
LINE		equ	320		; bytes to a line
PLAY_H		equ	440		; lines of level above the panel
PLAY_SCROLL_H	equ	432		;   and of a level too tall to fit:
					;   it scrolls 16 lines at a time
PANEL_X		equ	160		; the panel's left edge
SPLIT		equ	PLAY_H		; lines down to the panel's palette
POINTER_MAX_X	equ	640-16		; the pointer shape's top left
POINTER_MIN_Y	equ	-8
POINTER_MAX_Y	equ	480-9

; The game
GAME_SCREEN	equ	$b7b00		; its two 320x200 screens: this and
GAME_SCREEN_LEN	equ	$7d00		;   the next 32000 bytes
LEVEL_BITMAP	equ	$c7500		; the level: 4 planes, one after another
PLANE_SIZE	equ	$7b00
LEVEL_HEADER	equ	$19410		; 8: least scroll x, y  12: greatest
VIEWPORT	equ	$1c7cc		; play area: $14 width, $16 height
PALETTE_PANEL	equ	$1046		; 16 colours
MAIN_LOOP	equ	$3a72
TIMER_B_ON	equ	$49e0
LEVEL_VBL	equ	$48f4
TILES_ROWS	equ	$5c45		; moveq #n-1: tiles down the play area
TILES_COLS	equ	$5c47		;   and across, to refresh
MOUSE_X		equ	$1350		; pointer, as the keyboard routine has it
MOUSE_Y		equ	$1352
POINTER_X	equ	$1354		; pointer, as the game reads it
POINTER_Y	equ	$1356
BUTTONS		equ	$12d7		; bit 1: left button
; its variables, from a5
V_CAMERA_X	equ	$fe
V_CAMERA_Y	equ	$100
V_LEVEL_BPR	equ	$110		; bytes to a row of a level plane
V_SCROLL_MAX_X	equ	$118
V_SCROLL_MAX_Y	equ	$11a
V_SCROLL_LEFT	equ	$1ca		; flags: the pointer is at an edge
V_SCROLL_RIGHT	equ	$1cb
V_SCROLL_UP	equ	$1cc
V_SCROLL_DOWN	equ	$1cd
V_FRONT		equ	$1e6		; its screen on show
V_BACK		equ	$1ea		;   and the one it draws
V_POINTER	equ	$216		; pointer shape: 16 rows of 2 planes
V_VBL		equ	$21a		; what its VBL calls
V_POINTER_DRAWN	equ	$4d4
V_POINTER_HIDDEN	equ	$4d5

	org	BLOB

	jmp	tt_install

; ----------------------------------------------------------------------
; Called by the loader with the game unpacked at $1000, before it starts.
; Hooks the game if it is the one we know, and leaves it alone if not.

tt_install:
	movem.l	d0-d3/a0-a2,-(sp)
	lea	sites,a0
.site:	move.l	(a0)+,d0
	beq.s	.known
	movea.l	d0,a1
	move.w	(a0)+,d1		; length
	addq.l	#2,a0
	move.w	d1,d2
	subq.w	#1,d2
.byte:	cmpm.b	(a0)+,(a1)+
	bne.s	.done
	dbf	d2,.byte
	adda.w	d1,a0
	bra.s	.site
.known:	moveq	#1,d0			; the hooks
	moveq	#0,d1
	bsr	patch
	bsr	flush
.done:	movem.l	(sp)+,d0-d3/a0-a2
	rts

; Puts in (d1 = 0) or takes out (d1 = 1) every patch whose flag is d0.
patch:
	lea	sites,a0
.site:	move.l	(a0)+,d2
	beq.s	.done
	movea.l	d2,a1
	move.w	(a0)+,d2		; length
	cmp.w	(a0)+,d0
	bne.s	.next
	movea.l	a0,a2			; the game's bytes
	tst.w	d1
	bne.s	.copy
	adda.w	d2,a2			; ours
.copy:	move.w	d2,d3
	subq.w	#1,d3
.byte:	move.b	(a2)+,(a1)+
	dbf	d3,.byte
.next:	adda.w	d2,a0
	adda.w	d2,a0
	bra.s	.site
.done:	rts

; The 68030 may hold the code we just changed in its cache.
flush:
	move.l	d0,-(sp)
	movec	cacr,d0
	ori.w	#$0808,d0		; clear both caches
	movec	d0,cacr
	move.l	(sp)+,d0
	rts

; ----------------------------------------------------------------------
; Screen mode 0: a level is about to start. It has been loaded, and the
; game has set its scroll limits and where the view starts.

tt_enter:
	movem.l	d0-d7/a2-a4/a6,-(sp)
	lea	GAME_SCREEN,a0		; as the game does: its own screens,
	lea	GAME_SCREEN_LEN(a0),a1	;   which now only the panel uses
	move.l	a0,V_FRONT(a5)
	move.l	a1,V_BACK(a5)
	move.w	#$2700,sr

	bsr	window
	bsr	clear
	tst.b	tt_active
	bne.s	.on
	move.w	$ffff8262.w,tt_shifter
	moveq	#0,d0
	moveq	#0,d1
	bsr	patch
	st	tt_active
.on:	move.w	tt_vh,d0		; tiles to refresh: 8 lines each,
	addq.w	#7,d0
	lsr.w	#3,d0
	subq.w	#1,d0
	move.b	d0,TILES_ROWS
	move.w	tt_vw,d0		;   16 pixels wide
	lsr.w	#4,d0
	subq.w	#1,d0
	move.b	d0,TILES_COLS
	bsr	flush

	lea	VIEWPORT,a0		; the sprite routines clip to this
	move.w	tt_vw,$14(a0)
	move.w	tt_vh,$16(a0)

	move.l	#SCREEN_A,tt_front
	move.l	#SCREEN_B,tt_back
	bsr	show
	move.w	tt_shifter,d0
	andi.w	#$f8ff,d0
	ori.w	#$0400,d0		; TT medium
	move.w	d0,$ffff8262.w

	move.w	#(640-16)/2,(MOUSE_X).w	; the pointer starts in the middle
	move.w	#(PLAY_H-16)/2,(MOUSE_Y).w
	clr.b	V_POINTER_DRAWN(a5)
	clr.b	pointer_drawn
	clr.b	tt_dead

	move.l	#tt_timerb,$120.w
	jsr	TIMER_B_ON
	move.l	#LEVEL_VBL,V_VBL(a5)
	move.w	#$2300,sr
	movem.l	(sp)+,d0-d7/a2-a4/a6
	rts

; Works out the window from the level's header: how much of the level
; shows, where on the screen, and how far the view can scroll.
;
; The header holds the least and greatest scroll positions of a 320x160
; view, less 16. Those are in steps of 16 pixels, as scrolling is.
window:
	lea	LEVEL_HEADER,a0
	move.w	8(a0),d0		; least x, y
	move.w	10(a0),d1
	move.w	12(a0),d2
	sub.w	d0,d2
	addi.w	#320,d2			; the level's width
	andi.w	#$fff0,d2
	move.w	14(a0),d3
	sub.w	d1,d3
	addi.w	#160,d3			;   and height
	addi.w	#16,d0
	addi.w	#16,d1

	move.w	d0,d4			; greatest scroll x: none if it fits
	cmpi.w	#640,d2
	ble.s	.wide
	move.w	d2,d4
	subi.w	#640,d4
	add.w	d0,d4
	move.w	#640,d2
.wide:	move.w	d2,tt_vw
	move.w	d4,V_SCROLL_MAX_X(a5)

	move.w	d1,d5
	cmpi.w	#PLAY_H,d3
	ble.s	.tall
	move.w	d3,d5
	subi.w	#PLAY_SCROLL_H,d5
	add.w	d1,d5
	move.w	#PLAY_SCROLL_H,d3
.tall:	move.w	d3,tt_vh
	move.w	d5,V_SCROLL_MAX_Y(a5)

	move.w	#640,d6			; in the middle, on a 16 pixel column
	sub.w	d2,d6
	lsr.w	#1,d6
	andi.w	#$fff0,d6
	move.w	d6,tt_ox
	move.w	#PLAY_H,d7
	sub.w	d3,d7
	lsr.w	#1,d7
	move.w	d7,tt_oy
	mulu.w	#LINE,d7
	lsr.w	#1,d6
	ext.l	d6
	add.l	d6,d7
	move.l	d7,tt_winoff

	; The view starts where the level says, with as much again around
	; it as the bigger window has room for.
	move.w	V_CAMERA_X(a5),d6
	subi.w	#320,d2
	lsr.w	#1,d2
	sub.w	d2,d6
	sub.w	d0,d6
	andi.w	#$fff0,d6
	add.w	d0,d6
	cmp.w	d0,d6
	bge.s	.x0
	move.w	d0,d6
.x0:	cmp.w	d4,d6
	ble.s	.x1
	move.w	d4,d6
.x1:	move.w	d6,V_CAMERA_X(a5)
	move.w	V_CAMERA_Y(a5),d6
	subi.w	#160,d3
	lsr.w	#1,d3
	sub.w	d3,d6
	sub.w	d1,d6
	andi.w	#$fff0,d6
	add.w	d1,d6
	cmp.w	d1,d6
	bge.s	.y0
	move.w	d1,d6
.y0:	cmp.w	d5,d6
	ble.s	.y1
	move.w	d5,d6
.y1:	move.w	d6,V_CAMERA_Y(a5)
	rts

; Both screens to colour 0, which is what a level has behind it.
clear:
	lea	SCREEN_A,a0
	move.l	#SCREEN_SIZE*2/16-1,d0
	moveq	#0,d1
.long:	move.l	d1,(a0)+
	move.l	d1,(a0)+
	move.l	d1,(a0)+
	move.l	d1,(a0)+
	subq.l	#1,d0
	bpl.s	.long
	rts

; Shows tt_front and points tt_win at the window in tt_back.
show:
	move.l	tt_front,d0
	lsr.l	#8,d0
	lea	$ffff8201.w,a0
	movep.w	d0,0(a0)
	clr.b	$ffff820d.w
	move.l	tt_back,d0
	add.l	tt_winoff,d0
	move.l	d0,tt_win
	rts

; ----------------------------------------------------------------------
; Any other screen mode: back to ST low and the game's own code. The
; game sets its screen after this. Three ways in, one for each
; instruction a hook replaced.

tt_leave_d0_title:
	bsr.s	tt_leave
	move.l	#$edd00,d0
	rts
tt_leave_d0:
	bsr.s	tt_leave
	move.l	#GAME_SCREEN,d0
	rts
tt_leave_a0:
	bsr.s	tt_leave
	lea	GAME_SCREEN,a0
	rts

tt_leave:
	tst.b	tt_active
	beq.s	.done
	movem.l	d0-d3/a0-a2,-(sp)
	move.w	sr,-(sp)
	ori.w	#$0700,sr
	moveq	#0,d0
	moveq	#1,d1
	bsr	patch
	bsr	flush
	clr.b	tt_active
	clr.b	pointer_drawn
	clr.b	tt_dead
	lea	VIEWPORT,a0
	move.w	#320,$14(a0)
	move.w	#160,$16(a0)
	move.w	tt_shifter,$ffff8262.w
	lsr.w	(MOUSE_X).w		; the pointer: about where it was,
	move.w	(MOUSE_Y).w,d0		;   on a screen half the size
	asr.w	#1,d0
	move.w	d0,(MOUSE_Y).w
	move.w	(sp)+,sr
	movem.l	(sp)+,d0-d3/a0-a2
.done:	rts

; ----------------------------------------------------------------------
; The level, behind everything else: every frame, the part of the level
; bitmap in view is copied to the window. The bitmap keeps its four
; planes apart; the screen wants a word of each in turn.

tt_bg:
	movem.l	d3-d6,-(sp)
	lea	LEVEL_BITMAP,a0
	move.w	V_CAMERA_X(a5),d0
	asr.w	#4,d0
	add.w	d0,d0
	adda.w	d0,a0
	move.w	V_CAMERA_Y(a5),d1
	muls.w	V_LEVEL_BPR(a5),d1
	adda.l	d1,a0
	lea	PLANE_SIZE(a0),a1
	lea	PLANE_SIZE(a1),a2
	lea	PLANE_SIZE(a2),a3
	movea.l	tt_win,a4
	move.w	tt_vw,d0
	lsr.w	#1,d0			; bytes of screen a line
	move.w	#LINE,d1
	sub.w	d0,d1			;   and to the next
	lsr.w	#2,d0			; bytes of a plane's row
	move.w	V_LEVEL_BPR(a5),d2
	sub.w	d0,d2
	lsr.w	#1,d0			; columns of 16 pixels
	move.w	d0,d5
	lsr.w	#2,d5			; four at a time,
	andi.w	#3,d0			;   then the odd ones
	move.w	tt_vh,d7
	subq.w	#1,d7
.row:	move.w	d5,d6
	bra.s	.four
.cols:
	rept	4
	move.w	(a0)+,d3
	swap	d3
	move.w	(a1)+,d3
	move.l	d3,(a4)+
	move.w	(a2)+,d3
	swap	d3
	move.w	(a3)+,d3
	move.l	d3,(a4)+
	endr
.four:	dbf	d6,.cols
	move.w	d0,d6
	bra.s	.one
.col:	move.w	(a0)+,(a4)+
	move.w	(a1)+,(a4)+
	move.w	(a2)+,(a4)+
	move.w	(a3)+,(a4)+
.one:	dbf	d6,.col
	adda.w	d2,a0
	adda.w	d2,a1
	adda.w	d2,a2
	adda.w	d2,a3
	adda.w	d1,a4
	dbf	d7,.row
	movem.l	(sp)+,d3-d6
	rts

; ----------------------------------------------------------------------
; The frame is finished: the game has swapped its two screens. Copy the
; panel from the one it just drew into our back screen, then swap ours.

tt_flip:
	movem.l	d1-d6/a1-a2,-(sp)
	movea.l	V_FRONT(a5),a0
	lea	160*160(a0),a0
	movea.l	tt_back,a1
	adda.l	#PLAY_H*LINE+PANEL_X/2,a1
	moveq	#40-1,d1
.row:	moveq	#160/16-1,d0
.long:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	dbf	d0,.long
	lea	LINE-160(a1),a1
	dbf	d1,.row

	; The pointer moves to the new screen here, not at the next VBL as
	; the game does it: a TT's beam is nowhere near it yet, but an
	; emulator that takes the whole picture at the VBL would miss it.
	move.w	sr,-(sp)
	ori.w	#$0700,sr
	move.l	tt_back,d0
	move.l	tt_front,tt_back
	move.l	d0,tt_front
	bsr	show
	tst.b	V_POINTER_HIDDEN(a5)
	bne.s	.hidden
	bsr	tt_mouse
.hidden:
	move.w	(sp)+,sr
	movem.l	(sp)+,d1-d6/a1-a2
	jmp	MAIN_LOOP

; ----------------------------------------------------------------------
; Timer B. The game's VBL stops it, sets its count and starts it again;
; tt_vbl is the stop, and the count is patched to half of SPLIT.

tt_vbl:
	move.b	#0,$fffffa1b.w
	clr.b	split_half
	rts

tt_timerb:
	tas	split_half
	beq.s	.half			; half way: wait for the next
	move.b	#0,$fffffa1b.w
	movem.l	a0-a1,-(sp)
	lea	PALETTE_PANEL,a0
	lea	$ffff8240.w,a1
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	movem.l	(sp)+,a0-a1
.half:	bclr	#0,$fffffa0f.w
	rte

; ----------------------------------------------------------------------
; The pointer, every VBL. MOUSE_X and MOUSE_Y are where the keyboard
; routine has moved it to, as the top left of its 16x16 shape; the tip
; is 8 pixels in and down. Here those are places on our screen.
;
; The game is told a place of its own. Over the panel, that is where the
; tip would be on a panel 320 wide that starts PLAY_H lines down (the
; game's tests for the panel are patched from 160 to that). Above it,
; that is where the tip is in the window, which the game adds to the
; view's position to get a place in the level. Outside both, the game is
; told the nearest place in the window and tt_button hides the button.

tt_mouse:
	bsr	pointer_off
	move.w	(MOUSE_X).w,d1
	bpl.s	.x0
	moveq	#0,d1
.x0:	cmpi.w	#POINTER_MAX_X,d1
	ble.s	.x1
	move.w	#POINTER_MAX_X,d1
.x1:	move.w	d1,(MOUSE_X).w
	move.w	(MOUSE_Y).w,d2
	cmpi.w	#POINTER_MIN_Y,d2
	bge.s	.y0
	moveq	#POINTER_MIN_Y,d2
.y0:	cmpi.w	#POINTER_MAX_Y,d2
	ble.s	.y1
	move.w	#POINTER_MAX_Y,d2
.y1:	move.w	d2,(MOUSE_Y).w

	moveq	#0,d5			; outside the window and the panel?
	move.w	d1,d3
	move.w	d2,d4
	addq.w	#8,d3			; the tip
	addq.w	#8,d4
	cmpi.w	#PLAY_H,d4
	bge.s	.panel
	sub.w	tt_ox,d3
	bpl.s	.wx0
	moveq	#0,d3
	st	d5
.wx0:	cmp.w	tt_vw,d3
	blt.s	.wx1
	move.w	tt_vw,d3
	subq.w	#1,d3
	st	d5
.wx1:	sub.w	tt_oy,d4
	bpl.s	.wy0
	moveq	#0,d4
	st	d5
.wy0:	cmp.w	tt_vh,d4
	blt.s	.tell
	move.w	tt_vh,d4
	subq.w	#1,d4
	st	d5
	bra.s	.tell
.panel:	subi.w	#PANEL_X,d3
	bpl.s	.px0
	moveq	#0,d3
	st	d5
.px0:	cmpi.w	#320,d3
	blt.s	.tell
	move.w	#319,d3
	st	d5
.tell:	subq.w	#8,d3
	subq.w	#8,d4
	move.w	d3,(POINTER_X).w
	move.w	d4,(POINTER_Y).w
	move.b	d5,tt_dead

	moveq	#16,d4			; rows of the shape to draw,
	moveq	#0,d3			;   and to skip, above the screen
	tst.w	d2
	bpl.s	.top
	add.w	d2,d4
	move.w	d2,d3
	neg.w	d3
	lsl.w	#2,d3
	moveq	#0,d2
.top:	move.w	#480,d0			; and fewer at the bottom
	sub.w	d2,d0
	cmp.w	d0,d4
	ble.s	.rows
	move.w	d0,d4
.rows:	movea.l	tt_front,a1
	mulu.w	#LINE,d2
	adda.l	d2,a1
	move.w	d1,d0
	andi.w	#$fff0,d0
	lsr.w	#1,d0
	adda.w	d0,a1
	andi.w	#15,d1			; pixels to shift it right

	move.l	a1,pointer_at		; keep what is under it
	move.w	d4,pointer_rows
	lea	pointer_under,a0
	movea.l	a1,a2
	move.w	d4,d0
	subq.w	#1,d0
.keep:	move.l	(a2)+,(a0)+
	move.l	(a2)+,(a0)+
	move.l	(a2)+,(a0)+
	move.l	(a2)+,(a0)+
	lea	LINE-16(a2),a2
	dbf	d0,.keep
	st	pointer_drawn

	movea.l	V_POINTER(a5),a0	; planes 0 and 1; the others cleared
	adda.w	d3,a0
	subq.w	#1,d4
.draw:	moveq	#-1,d2
	moveq	#0,d0
	moveq	#0,d6
	move.w	(a0)+,d0
	move.w	(a0)+,d6
	move.w	d0,d2
	or.w	d6,d2
	not.w	d2
	ror.l	d1,d0
	ror.l	d1,d6
	ror.l	d1,d2
	and.w	d2,(a1)
	or.w	d0,(a1)+
	and.w	d2,(a1)
	or.w	d6,(a1)+
	and.w	d2,(a1)+
	and.w	d2,(a1)+
	swap	d0
	swap	d6
	swap	d2
	and.w	d2,(a1)
	or.w	d0,(a1)+
	and.w	d2,(a1)
	or.w	d6,(a1)+
	and.w	d2,(a1)+
	and.w	d2,(a1)+
	lea	LINE-16(a1),a1
	dbf	d4,.draw
	rts

; Puts back what was under the pointer.
pointer_off:
	tst.b	pointer_drawn
	beq.s	.done
	movea.l	pointer_at,a1
	lea	pointer_under,a0
	move.w	pointer_rows,d0
	subq.w	#1,d0
.back:	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	lea	LINE-16(a1),a1
	dbf	d0,.back
	clr.b	pointer_drawn
.done:	rts

; The left button, for the game: not pressed when the pointer is over
; neither the level nor the panel.
tt_button:
	tst.b	tt_dead
	bne.s	.none
	btst	#1,(BUTTONS).w
	rts
.none:	cmp.w	d0,d0
	rts

; The view scrolls while the pointer is pushed against an edge of the
; screen.
tt_edges:
	move.w	(MOUSE_X).w,d0
	sle	V_SCROLL_LEFT(a5)
	cmpi.w	#POINTER_MAX_X,d0
	sge	V_SCROLL_RIGHT(a5)
	move.w	(MOUSE_Y).w,d0
	cmpi.w	#POINTER_MIN_Y,d0
	sle	V_SCROLL_UP(a5)
	cmpi.w	#POINTER_MAX_Y,d0
	sge	V_SCROLL_DOWN(a5)
	rts

; ----------------------------------------------------------------------

	include	"tt_lifted.s"

	even
sites:
	include	"tt_sites.s"

	even
tt_front:	dc.l	SCREEN_A	; the screen on show
tt_back:	dc.l	SCREEN_B	;   and the one being drawn
tt_win:		dc.l	SCREEN_B	; the window's top left in tt_back,
tt_winoff:	dc.l	0		;   and how far into a screen that is
tt_vw:		dc.w	320		; the window: its size,
tt_vh:		dc.w	160
tt_ox:		dc.w	0		;   and its place on the screen
tt_oy:		dc.w	0
tt_shifter:	dc.w	0		; the TT's video mode outside a level
tt_active:	dc.b	0		; a level is up
tt_dead:	dc.b	0		; the pointer is over nothing
split_half:	dc.b	0		; Timer B has counted half way down
pointer_drawn:	dc.b	0
pointer_rows:	dc.w	0
pointer_at:	dc.l	0
pointer_under:	ds.b	16*16
